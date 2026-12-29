#!/usr/bin/env bash
# Lints the chart and validates what it renders for every file in charts/sail/ci.
set -euo pipefail
cd "$(dirname "$0")/.."
chart=charts/sail

for values in "$chart"/values.yaml "$chart"/ci/*.yaml; do
  echo "== $values"
  helm lint --strict --quiet "$chart" -f "$values"
  helm template t "$chart" -f "$values" |
    kubeconform -strict -summary -kubernetes-version 1.34.0 \
      -schema-location default \
      -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json'
done

echo "== managed options are rejected"
for option in config.mode config.kubernetes.image config.cluster.driver_listen_port; do
  if helm template t "$chart" --set "$option=x" >/dev/null 2>&1; then
    echo "$option was accepted" >&2
    exit 1
  fi
done

echo "== the chart uses the image that this repository builds"
app=$(sed -n 's/^appVersion: "\(.*\)"/\1/p' "$chart/Chart.yaml")
tag=$(sed -n 's/^  tag: //p' "$chart/values.yaml")
version=$(sed -n 's/^pysail==//p' images/sail/requirements.in)
image=$version-r$(cat images/sail/REVISION)
[[ "$app" == "$version" && "$tag" == "$image" ]] ||
  { echo "chart uses $app and $tag, but the image is $version and $image" >&2; exit 1; }
grep -q "^pysail==$version " images/sail/requirements.txt || { echo "run images/sail/lock.sh" >&2; exit 1; }
