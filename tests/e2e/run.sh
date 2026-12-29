#!/usr/bin/env bash
# Installs the chart in a new namespace that enforces the restricted Pod Security
# Standard, runs an interactive and a batch workload, and cleans up.
# Arguments are passed to `helm install`. Set KUBE_CONTEXT to choose a cluster,
# and KEEP=1 to keep the namespace.
set -euo pipefail
cd "$(dirname "$0")/../.."
ns=${NAMESPACE:-sail-e2e}
context=${KUBE_CONTEXT:-$(kubectl config current-context)}
k() { kubectl --context "$context" -n "$ns" "$@"; }
h() { helm --kube-context "$context" -n "$ns" "$@"; }
workers=sail-kubernetes/release=sail,sail-kubernetes/role=worker

kubectl --context "$context" create namespace "$ns"
cleanup() { [[ -n "${KEEP:-}" ]] || kubectl --context "$context" delete namespace "$ns" --wait=false; }
trap cleanup EXIT
kubectl --context "$context" label namespace "$ns" pod-security.kubernetes.io/enforce=restricted

h install sail charts/sail -f tests/e2e/values.yaml "$@"
k rollout status deploy/sail --timeout=120s

job() { k get jobs -o name | grep "/sail-$1-"; }
echo "== interactive query, batch job and failing job"
h test sail --timeout 3m & test_pid=$!
k wait --for=condition=complete "$(job batch)" --timeout=120s & batch_pid=$!
k wait --for=condition=failed "$(job failing)" --timeout=120s & failing_pid=$!
wait "$test_pid"; wait "$batch_pid"; wait "$failing_pid"
k logs "$(job batch)" | grep 'udf ran on'

echo "== workers have no Kubernetes credentials"
if [[ "$(k auth can-i create pods --as "system:serviceaccount:$ns:sail-worker" || true)" != no ]]; then
  echo "workers can create pods" >&2; exit 1
fi

echo "== only labelled clients reach the Spark Connect port, and nobody else the driver port"
image=$(k get deploy sail -o jsonpath='{.spec.template.spec.containers[0].image}')
server_ip=$(k get pod -l app.kubernetes.io/component=server -o jsonpath='{.items[0].status.podIP}')
probe() { # name, client label, expected result for ports 50051 and 50052
  k apply -f - <<EOF
apiVersion: v1
kind: Pod
metadata: {name: $1, labels: {sail-kubernetes/client: "$2"}}
spec:
  restartPolicy: Never
  automountServiceAccountToken: false
  securityContext: {runAsNonRoot: true, seccompProfile: {type: RuntimeDefault}}
  containers:
    - name: probe
      image: $image
      command: [python3, -c]
      args:
        - |
          import socket
          def is_open(port):
              try:
                  socket.create_connection(("$server_ip", port), 5).close()
                  return True
              except OSError:
                  return False
          result = [is_open(50051), is_open(50052)]
          print(result)
          assert result == $3
      securityContext: {allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}}
EOF
}
probe client true "[True, False]"
probe stranger false "[False, False]"
k wait --for=jsonpath='{.status.phase}'=Succeeded pod/client pod/stranger --timeout=60s

echo "== workers are removed when their session ends"
for _ in $(seq 30); do
  left=$(k get pods -l "$workers" --field-selector=status.phase!=Succeeded,status.phase!=Failed -o name)
  [[ -z "$left" ]] && break
  sleep 2
done
[[ -z "$left" ]] || { echo "still running: $left" >&2; exit 1; }
echo "all checks passed"
