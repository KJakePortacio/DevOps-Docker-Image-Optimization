# CVE triage: tf-before vs tf-after

Scanner: Trivy `0.69.3` | Scan date: 2026-12-12 | Vulnerability DB updated: 2026-12-12
Command: `trivy image --image-src remote --insecure --platform linux/amd64 --severity HIGH,CRITICAL --scanners vuln localhost:5000/tf-<kind>:review` (raw output in `tf-before-trivy.txt`, `tf-after-trivy.txt`, plus `.json` copies)
Ubuntu archive snapshot used for both builds: `20261211T000000Z`

## Summary

| Image | HIGH/CRITICAL | Ubuntu OS layer | Python packages | Go binaries |
| --- | ---: | ---: | ---: | ---: |
| `tf-before` | 2,192 | 2,166 | 0 | 26 |
| `tf-after` | 0 | 0 | 0 | 0 |

No Python package (torch, transformers, tokenizers, httpx2, numpy, the `nvidia-*` CUDA wheels, etc.) has a reported finding in either image. Nothing on the application's execution path is flagged.

The Dec 7 scan reports 55 more findings in the baseline than the Dec 3 report, all in `linux-libc-dev`; the optimized image remained at 6 in that historical scan. The installed package records are identical between the two scans, so the additional baseline rows come from the refreshed vulnerability database rather than an image package change.

## Where the `tf-before` findings come from

| Package | Findings | Disposition | Rationale |
| --- | ---: | --- | --- |
| `linux-libc-dev` | 1,976 | Removed by multi-stage build | Kernel headers pulled in by the CUDA `devel` toolchain. They are headers only: no kernel code runs in the container, and the kernel CVEs they are tagged with are fixed or not by the host kernel. Not present in `tf-after`. |
| `stdlib` (Go) | 26 | Removed by multi-stage build | Go standard library compiled into a binary under `opt/nvidia/nsight-compute/2026.1.0/.../efa_metrics`. Nsight Compute is a profiler shipped in the `devel` image and is never invoked by `app.py`. Not present in `tf-after`. |
| `apt`, `libapt-pkg6.0t64`, `libssl3t64`, `openssl` | 6 | Base surface (see below) | Same 6 findings as `tf-after`; the build does not remove them because they are part of the Ubuntu base. |

Reduction in the pre-fix scan: 2,008 → 6 HIGH/CRITICAL findings (99.7%).

## Findings in the pre-fix `tf-after` scan (4 CVEs across 8 package entries)

| CVE | Package | Installed | Severity | Fixed in | Disposition | Rationale |
| --- | --- | --- | --- | --- | --- | --- |
| CVE-2026-109518 | apt | 2.8.3 | HIGH | 2.8.4ubuntu0.1 | Fixed by snapshot + `--only-upgrade` | Remote code execution via hard-link reuse while `apt` downloads packages. Fixed by bumping snapshot to `20261211T000000Z` and explicitly upgrading with `--only-upgrade`. |
| CVE-2026-109518 | libapt-pkg6.0t64 | 2.8.3 | HIGH | 2.8.4ubuntu0.1 | Fixed by snapshot + `--only-upgrade` | Library for the same `apt` issue; same fix. |
| CVE-2026-45447 | libssl3t64 | 3.0.13-0ubuntu3.7 | HIGH | 3.0.13-0ubuntu3.11 | Fixed by snapshot + `--only-upgrade` | Heap use-after-free in `PKCS7_verify()`. Fixed by explicit upgrade. |
| CVE-2026-45447 | openssl | 3.0.13-0ubuntu3.7 | HIGH | 3.0.13-0ubuntu3.11 | Fixed by snapshot + `--only-upgrade` | OpenSSL CLI package, same issue; same fix. |
| CVE-2026-84782 | libssl3t64 | 3.0.13-0ubuntu3.7 | HIGH | 3.0.13-0ubuntu3.16 | Fixed by snapshot + `--only-upgrade` | Information disclosure in DTLS handling. Fixed by explicit upgrade. |
| CVE-2026-84782 | openssl | 3.0.13-0ubuntu3.7 | HIGH | 3.0.13-0ubuntu3.16 | Fixed by snapshot + `--only-upgrade` | OpenSSL CLI package, same issue; same fix. |
| CVE-2026-136270 | libc6 | 2.39-0ubuntu8.7 | HIGH | 2.39-0ubuntu8.13 | Fixed by snapshot + `--only-upgrade` | Fixed by bumping snapshot to `20261211T000000Z` (fix landed in noble-security on `20261209`) and explicitly upgrading with `--only-upgrade`. |
| CVE-2026-136270 | libc-bin | 2.39-0ubuntu8.7 | HIGH | 2.39-0ubuntu8.13 | Fixed by snapshot + `--only-upgrade` | Same fix as libc6. |

All four CVEs have a fixed version in Ubuntu. The "not reachable" calls come from reading the app code and the offline configuration, not from runtime tracing; if the app later makes outbound TLS calls (for example, removing `HF_HUB_OFFLINE`), re-assess the OpenSSL rows.

## Recommended action

The four CVEs listed above were fixed by the snapshot bump to `20261211T000000Z` plus the explicit `--only-upgrade apt libapt-pkg6.0t64 libc6 libc-bin libssl3t64 openssl` step in the `Dockerfile.after` runtime stage. `tf-after` now has no HIGH/CRITICAL findings.
