# CVE triage: round-3 scans for tf-before vs tf-after

Scanner: Trivy `0.69.3` | Scan date: 2026-12-08 | Vulnerability DB updated: 2026-12-07 13:03 UTC; downloaded: 2026-12-08 12:45 UTC
Ubuntu archive snapshot used for both builds: `20261208T000000Z`
Scan scope: HIGH/CRITICAL vulnerabilities from the OS and language package scanners. Raw text and JSON reports are in this directory.

These are archived snapshot-based scan results, not current live-repository results. Since Dec 10, the Dockerfiles use live Ubuntu repositories because the snapshot service returned HTTP 503. Regenerate both images and scans successfully before treating a new report as current.

## Summary

| Image | HIGH/CRITICAL | Ubuntu OS findings | Python package findings | Go binary findings |
| --- | ---: | ---: | ---: | ---: |
| `tf-before` | 2,002 (1,882 HIGH, 120 CRITICAL) | 1,976 | 0 | 26 |
| `tf-after` | 0 | 0 | 0 | 0 |

The optimized image has no HIGH/CRITICAL package findings in this scan. Compared with the round-2 reports preserved in [`round2/`](round2/), its six APT and OpenSSL findings no longer appear. The rebuilt optimized image reports `apt` and `libapt-pkg6.0t64` at `2.8.4ubuntu0.1`, and `libssl3t64` and `openssl` at `3.0.13-0ubuntu3.18`.

The round-3 baseline still has 2,002 findings because it intentionally uses the CUDA `devel` image. It has 1,976 `linux-libc-dev` findings and 26 findings in the Go standard library bundled with Nsight Compute. These findings are absent from `tf-after`, which uses the CUDA runtime image. The disposition is based on image composition and app-code review, not runtime tracing; reassess if the optimized image or application starts using those components.

## Finding sources in `tf-before`

| Package | Findings | Disposition | Rationale |
| --- | ---: | --- | --- |
| `linux-libc-dev` | 1,976 | Removed by the multi-stage build | Kernel development headers are pulled into the CUDA `devel` image and are not used by the inference application. The associated kernel vulnerabilities depend on the host kernel; this container does not run its own kernel. |
| `stdlib` (Go) | 26 | Removed by the multi-stage build | The Go standard library is embedded in an Nsight Compute `efa_metrics` binary shipped with the development image. The application does not invoke that profiler binary. |

## Round-2 comparison

The archived round-2 reports were generated against snapshot `20261201T000000Z` and recorded 2,008 findings in `tf-before` and six in `tf-after`. Those six rows covered three CVEs across `apt`, `libapt-pkg6.0t64`, `libssl3t64`, and `openssl`: `CVE-2026-109518`, `CVE-2026-45447`, and `CVE-2026-84782`. The updated snapshot fixed the affected packages in both images; the round-3 Trivy reports above no longer flag them. The full round-2 report and reachability notes remain in [`round2/TRIAGE.md`](round2/TRIAGE.md).

Trivy results are time-sensitive and can change when the vulnerability database changes. Preserve the scan date, Trivy version, database metadata, and Ubuntu package source whenever refreshing these reports; record the snapshot ID when a dated snapshot is used.
