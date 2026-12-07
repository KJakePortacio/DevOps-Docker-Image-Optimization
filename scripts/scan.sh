#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

missing=0
for n in before after; do
  image="tf-$n"
  if ! docker image inspect "$image" >/dev/null 2>&1; then
    echo "Required image '$image' is not built. Build it first with: docker build --pull -f Dockerfile.$n -t $image ." >&2
    missing=1
  fi
done
if [ "$missing" -ne 0 ]; then
  exit 1
fi

mkdir -p scans
for n in before after; do
  trivy image --severity HIGH,CRITICAL --scanners vuln "tf-$n" > "scans/tf-$n-trivy.txt"
  trivy image --severity HIGH,CRITICAL --scanners vuln --format json -o "scans/tf-$n-trivy.json" "tf-$n"
done
trivy version | head -3 | tee scans/trivy-version.txt
echo "Now fill in scans/TRIAGE.md from the JSON output."
