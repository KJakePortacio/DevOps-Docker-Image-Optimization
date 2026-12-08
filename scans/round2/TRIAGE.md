# CVE triage: round-2 baseline for tf-before vs tf-after

Scanner: Trivy `0.69.3` | Scan date: 2026-12-07 | Vulnerability DB updated: 2026-12-07
Command: `trivy image --image-src remote --insecure --platform linux/amd64 --severity HIGH,CRITICAL --scanners vuln localhost:5000/tf-<kind>:review` (raw output in `tf-before-trivy.txt`, `tf-after-trivy.txt`, plus `.json` copies)
Ubuntu archive snapshot used for both builds: `20261201T000000Z`

## Summary

| Image | HIGH/CRITICAL | Ubuntu OS layer | Python packages | Go binaries |
| --- | ---: | ---: | ---: | ---: |
| `tf-before` | 2,008 (1,888 HIGH, 120 CRITICAL) | 1,982 | 0 | 26 |
| `tf-after` | 6 (6 HIGH, 0 CRITICAL) | 6 | 0 | 0 |

No Python package (torch, transformers, tokenizers, httpx2, numpy, the `nvidia-*` CUDA wheels, etc.) has a reported finding in either image. Nothing on the application's execution path is flagged.

The Dec 7 scan reports 55 more findings in the baseline than the Dec 3 report, all in `linux-libc-dev`; the optimized image remains at 6. The installed package records are identical between the two scans, so the additional baseline rows come from the refreshed vulnerability database rather than an image package change.

## Where the `tf-before` findings come from

| Package | Findings | Disposition | Rationale |
| --- | ---: | --- | --- |
| `linux-libc-dev` | 1,976 | Removed by multi-stage build | Kernel headers pulled in by the CUDA `devel` toolchain. They are headers only: no kernel code runs in the container, and the kernel CVEs they are tagged with are fixed or not by the host kernel. Not present in `tf-after`. |
| `stdlib` (Go) | 26 | Removed by multi-stage build | Go standard library compiled into a binary under `opt/nvidia/nsight-compute/2026.1.0/.../efa_metrics`. Nsight Compute is a profiler shipped in the `devel` image and is never invoked by `app.py`. Not present in `tf-after`. |
| `apt`, `libapt-pkg6.0t64`, `libssl3t64`, `openssl` | 6 | Base surface (see below) | Same 6 findings as `tf-after`; the build does not remove them because they are part of the Ubuntu base. |

Reduction: 2,008 → 6 HIGH/CRITICAL findings (99.7%).

## Remaining findings in `tf-after` (3 CVEs across 4 packages)

| CVE | Package | Installed | Severity | Fixed in | Disposition | Rationale |
| --- | --- | --- | --- | --- | --- | --- |
| CVE-2026-109518 | apt | 2.8.3 | HIGH | 2.8.4ubuntu0.1 | Base surface | Remote code execution via hard-link reuse while `apt` downloads packages. Triggers only when `apt` fetches from a malicious source. `apt` is not run at runtime, the container runs as uid 1001, and the app does no package installs. |
| CVE-2026-109518 | libapt-pkg6.0t64 | 2.8.3 | HIGH | 2.8.4ubuntu0.1 | Base surface | Library for the same `apt` issue; same reasoning. |
| CVE-2026-45447 | libssl3t64 | 3.0.13-0ubuntu3.7 | HIGH | 3.0.13-0ubuntu3.11 | Base surface (not reachable from app code) | Heap use-after-free in `PKCS7_verify()`. `app.py` never calls PKCS7 verification, and `HF_HUB_OFFLINE=1` means no network TLS at runtime. |
| CVE-2026-45447 | openssl | 3.0.13-0ubuntu3.7 | HIGH | 3.0.13-0ubuntu3.11 | Base surface | OpenSSL CLI package, same issue; the CLI is not invoked. |
| CVE-2026-84782 | libssl3t64 | 3.0.13-0ubuntu3.7 | HIGH | 3.0.13-0ubuntu3.16 | Base surface (not reachable from app code) | Information disclosure in DTLS handling. DTLS is not used. |
| CVE-2026-84782 | openssl | 3.0.13-0ubuntu3.7 | HIGH | 3.0.13-0ubuntu3.16 | Base surface | OpenSSL CLI package, same issue. |

All three CVEs have a fixed version in Ubuntu. The "not reachable" calls come from reading the app code and the offline configuration, not from runtime tracing; if the app later makes outbound TLS calls (for example, removing `HF_HUB_OFFLINE`), re-assess the OpenSSL rows.

## Follow-up after the baseline scan

These findings describe images built with `20261201T000000Z`; they are retained as the round-2 comparison baseline. The Dockerfiles now use `UBUNTU_SNAPSHOT=20261208T000000Z` and explicitly install or upgrade `apt`, `libapt-pkg6.0t64`, `libssl3t64`, and `openssl` from that snapshot. Rebuild both images and rescan to verify the resulting package versions, then update this table with the new counts. The current table does not claim the new images have been rebuilt or rescanned.
