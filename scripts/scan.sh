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
TRIVY_TIMEOUT="${TRIVY_TIMEOUT:-20m}"
tmpdir="$(mktemp -d scans/.trivy-scan.XXXXXX)"
trap 'rm -rf "$tmpdir"' EXIT

for n in before after; do
  trivy image --timeout "$TRIVY_TIMEOUT" --severity HIGH,CRITICAL --scanners vuln "tf-$n" > "$tmpdir/tf-$n-trivy.txt"
  trivy image --timeout "$TRIVY_TIMEOUT" --severity HIGH,CRITICAL --scanners vuln --format json -o "$tmpdir/tf-$n-trivy.json" "tf-$n"
done

trivy version > "$tmpdir/trivy-version.txt"
for report in tf-before-trivy.txt tf-before-trivy.json tf-after-trivy.txt tf-after-trivy.json trivy-version.txt; do
  mv "$tmpdir/$report" "scans/$report"
done

echo "Now fill in scans/TRIAGE.md from the JSON output."
