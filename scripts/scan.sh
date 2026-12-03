set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p scans
for n in before after; do
  trivy image --severity HIGH,CRITICAL --scanners vuln "tf-$n" > "scans/tf-$n-trivy.txt"
  trivy image --severity HIGH,CRITICAL --scanners vuln --format json -o "scans/tf-$n-trivy.json" "tf-$n"
done
trivy version | head -3 | tee scans/trivy-version.txt
echo "Now fill in scans/TRIAGE.md from the JSON output."