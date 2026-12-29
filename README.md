# sail-kubernetes

A Helm chart and container image for running [Sail](https://github.com/lakehq/sail), LakeSail's Rust-native Spark Connect engine, on Kubernetes.

This is a community project. It is not affiliated with LakeSail, or with Istio's [Sail Operator](https://github.com/istio-ecosystem/sail-operator).

| Artifact | Location |
|---|---|
| Chart | `oci://ghcr.io/ams0/charts/sail` |
| Image | `ghcr.io/ams0/sail` (amd64, arm64) |

## Quick start

Use a dedicated namespace that enforces the `restricted` Pod Security Standard:

```bash
kubectl create namespace sail
kubectl label namespace sail pod-security.kubernetes.io/enforce=restricted
helm install sail oci://ghcr.io/ams0/charts/sail -n sail
helm test sail -n sail
```

Connect from your machine with `pip install pyspark-client`:

```bash
kubectl -n sail port-forward svc/sail 50051:50051
```

```python
from pyspark.sql import SparkSession

spark = SparkSession.builder.remote("sc://localhost:50051").getOrCreate()
spark.range(1000).selectExpr("sum(id)").show()
```

## How it works

The chart runs one Spark Connect server. Each Spark session gets a driver inside the server, and the driver creates worker pods when it needs them and removes them when they are idle. Sail does this itself, so no operator is involved.

```
client ──50051──▶ server pod (one driver per session) ──creates──▶ worker pods
                        ▲────────────50052 / 50053─────────────────────┘
```

## Batch jobs

Each entry in `jobs` runs a PySpark script with its own driver and workers. A `spark` session is already defined in the script. Set `server.enabled: false` if you only need jobs.

```yaml
jobs:
  nightly:
    schedule: "0 2 * * *"        # a CronJob; leave it out for a one-off Job
    script: |
      spark.read.parquet("s3://bucket/in").groupBy("k").count().write.parquet("s3://bucket/out")
  from-image:
    file: /app/etl.py            # a script in your own image
```

A one-off Job runs again when its script, configuration or image changes.

## Configuration

`config` takes any [Sail option](https://docs.lakesail.com/sail/latest/reference/configuration/) and applies it to the driver and the workers:

```yaml
config:
  cluster:
    worker_max_count: 10
    shuffle_backend:
      type: storage
      storage:
        path: s3://bucket/shuffle
extraEnvFrom:
  - secretRef:
      name: s3-credentials       # AWS_ACCESS_KEY_ID and so on
```

See [values.yaml](charts/sail/values.yaml) for everything else.

## Before you use it in production

- **Access to port 50051 is control of the namespace.** Sail has no authentication, and client Python can run in the driver, which can create pods. A client can therefore use every Secret and ServiceAccount in the namespace. Keep Sail in its own namespace with the `restricted` label shown above, which stops such pods from reaching the node.
- **Clients must be allowed.** Pods need the label `sail-kubernetes/client: "true"` to connect (`networkPolicy.clients`), provided that your CNI enforces NetworkPolicy. Put TLS and authentication in front before you expose the server (`grpcRoute`).
- **User code can read your credentials and reach the network.** Everything in `extraEnv` and `extraEnvFrom` is visible to UDFs, so use narrowly scoped credentials. Outgoing traffic, including cloud metadata endpoints, is open unless you set `networkPolicy.egress`.
- **Traffic between the driver and the workers is not encrypted.** Use a service mesh or CNI encryption if you need that.
- **A server restart loses all sessions.** Sessions live in one pod, so the server cannot have more replicas.
- **Worker limits apply per session.** Use `resourceQuota` in a dedicated namespace to cap the total.
- **Match Python versions for UDFs.** The client and the image need the same minor version. The default image has Python 3.12; use a tag such as `0.8.0-r1-py3.13` for another one.
- **The image installs the PyPI wheel.** Sail recommends building from source when performance is critical; set `image.repository` to use your own build.

Pods run as non-root with a read-only root filesystem and meet the `restricted` Pod Security Standard. Workers get no Kubernetes credentials.

## Repository layout

```
charts/sail/     Helm chart
images/sail/     Dockerfile
tests/           lint and end-to-end tests
```

## Development

```bash
tests/lint.sh                                  # needs helm and kubeconform
docker build -t sail:dev images/sail
kind create cluster && kind load docker-image sail:dev
tests/e2e/run.sh --set image.repository=sail --set image.tag=dev
```

Publishing happens on pushes to `main`:

- **Image:** a change in `images/sail` publishes `<sail version>-r<revision>-py<python version>`, and without the suffix for Python 3.12. These tags are never overwritten. `<sail version>` and `latest` move to the newest revision.
- **Chart:** a change in `charts/sail` publishes the version in `Chart.yaml` if it does not exist yet, so bump it to release.

To move to a new Sail release, edit `images/sail/requirements.in`, run `images/sail/lock.sh`, and reset `images/sail/REVISION` to 1. Then update `image.tag` in `values.yaml`, and `appVersion` and `version` in `Chart.yaml`. For base image or dependency updates, bump `REVISION` instead.

## License

[Apache-2.0](LICENSE)
