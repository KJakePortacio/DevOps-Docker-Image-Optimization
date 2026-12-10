# GPU Inference Docker Image Optimization

**Author:** Khristian Jake Portacio

**Date:** 2026-12-10

This project compares two ways to package a small Hugging Face Transformers sentiment model for NVIDIA GPU inference.

## What the two images demonstrate

| | Before (`Dockerfile.before`) | After (`Dockerfile.after`) |
| --- | --- | --- |
| CUDA base | `nvidia/cuda:13.2.0-cudnn-devel-ubuntu24.04` | CUDA `devel` for building, `runtime` for the final stage |
| Dependencies | Copies the application before installing dependencies | Installs pinned dependencies before copying application code, so source edits can reuse the dependency layer |
| Model weights | Downloaded from Hugging Face each time a fresh container starts | Downloaded during the image build and included in the image |
| CUDA toolkit tools | Kept in the final image | Development tools are left in the build stage |

The optimized image deliberately bakes the small model into the image to make startup independent of Hugging Face availability. This increases the image by the model's weight size, but avoids downloading weights at runtime. Mounting a persistent Hugging Face cache is another option when images should stay smaller and hosts can retain model files. Lazy image pulling can defer fetching image layers, but requires a compatible snapshotter and is not configured in this project. See [Hugging Face model cache documentation](https://huggingface.co/docs/transformers/v4.57.1/en/installation) and [Docker lazy pulling](https://docs.docker.com/engine/storage/containerd/).

The before image was constructed as a naive starting point. A more realistic baseline would use a multi-stage single-engine build without model baking.

## CUDA and image choice

Both Dockerfiles use CUDA 13.2 with PyTorch 2.15.0. The `devel` base includes development components for building CUDA extensions; the final runtime image does not need those tools for this inference app. NVIDIA publishes versioned [CUDA runtime and devel image tags](https://hub.docker.com/r/nvidia/cuda/tags?name=13.2.0-ubuntu24.04), and PyTorch documents its [CUDA build compatibility](https://github.com/pytorch/pytorch/blob/main/RELEASE.md). The host needs a working NVIDIA driver and NVIDIA Container Toolkit. The application checks `torch.cuda.is_available()`, moves the model and inputs to CUDA when available, and prints the selected device.

## Dependency verification

`requirements.txt` lists the direct dependencies. `requirements.lock` pins the full dependency set used by both Docker builds. The requested versions are published: [torch 2.15.0](https://pypi.org/project/torch/2.15.0/) has a CPython 3.12 Linux wheel, [transformers 5.24.1](https://pypi.org/project/transformers/5.24.1/) supports Python 3.11+ and PyTorch 2.6+, and [regex 2026.11.30](https://pypi.org/project/regex/2026.11.30/) was published on Nov 30, 2026.

Run the resolver check in a networked environment with access to PyPI:

```sh
./scripts/verify-deps.sh
```

The script creates a temporary virtual environment and asks pip to resolve every pin in `requirements.lock` without installing the large packages. The Docker builds separately install the complete lock into a new virtual environment.

## Runtime hardening

The final stage of `Dockerfile.after` creates `inference` with UID/GID 1001, adds it to the `video` and `render` groups, and switches to it with `USER inference` after the application and model files are copied. The model cache and virtual environment remain root-owned and readable by the app. `HF_HUB_OFFLINE=1` keeps model loading local.

Check the configured identity with:

```sh
docker run --rm --gpus all --entrypoint id tf-after
```

If the GPU is not visible, pass the host's render group with `--group-add "$(getent group render | cut -d: -f2)"`.

## CVE scans and triage

The checked-in Trivy `0.69.3` reports are historical round-3 scans, generated on Dec 8, 2026, against images built with Ubuntu snapshot `20261208T000000Z`. Since Dec 10, the Dockerfiles use Ubuntu's live repositories because the snapshot service was returning HTTP 503; these reports do not describe images built with the current setup. The prior round-2 reports and triage are preserved in [`scans/round2/`](scans/round2/). Local runs of `scripts/scan.sh` refresh the top-level reports in `scans/` after both image scans succeed. CI does not replace or commit those files: each run writes reports with the same filenames (`tf-before-trivy.json` and `tf-after-trivy.json`) under the runner's temporary directory and uploads them as a run-specific artifact retained for 30 days. Thus committed scan history is kept, while CI reports are retained separately by run. The local script checks that both images exist and prints build commands if either is missing; it uses a 20-minute Trivy timeout by default (`TRIVY_TIMEOUT` can override it). The recorded scan summary and triage are in [`scans/TRIAGE.md`](scans/TRIAGE.md).

| Image | HIGH | CRITICAL | Total | Findings by image component |
| --- | ---: | ---: | ---: | --- |
| `tf-before` | 1,882 | 120 | 2,002 | 1,976 Ubuntu OS findings and 26 Go binary findings |
| `tf-after` | 0 | 0 | 0 | No HIGH/CRITICAL findings |

The round-2 scans reported 2,008 findings in `tf-before` and six in `tf-after`. In the archived round-3 scan, the APT and OpenSSL packages were updated in both images; `tf-after` had no HIGH/CRITICAL findings, and the six package findings from round 2 no longer appeared. The remaining `tf-before` findings are in `linux-libc-dev` and a Go standard library bundled with Nsight Compute in the CUDA development image. Triage is a static review of the app and image configuration, not runtime tracing.

The archived round-3 images used `UBUNTU_SNAPSHOT=20261208T000000Z` and installed or upgraded `apt`, `libapt-pkg6.0t64`, `libssl3t64`, and `openssl` from that snapshot. Those images reported package versions `2.8.4ubuntu0.1` for APT and `3.0.13-0ubuntu3.18` for OpenSSL, with no HIGH/CRITICAL findings in `tf-after`. Current Dockerfiles use the live Ubuntu repositories configured in the pinned CUDA base images, with bounded APT retries and strict update error handling. Package versions may therefore change between builds. Scanner results can also change as the Trivy vulnerability database is updated, so record the build date, package versions, scan date, and tool version with each refresh.

## Continuous integration

`.github/workflows/docker.yml` runs Hadolint on both Dockerfiles, resolves every pin in `requirements.lock`, builds both images, and scans them with Trivy `0.69.3`. The workflow fails if `tf-after` has any HIGH/CRITICAL package findings; the budget is zero. The archived round-3 scan passed this budget, but a fresh scan is required for images built with the current live-repository setup. The gate counts package-vulnerability rows and prints vulnerability IDs present in `tf-after` but absent from `tf-before`.

Cache policy: enable Buildx's GitHub Actions cache backend with separate `tf-before` and `tf-after` scopes and `mode=max` to cache intermediate stages. Cache export failures are non-fatal, so the cache is an optimization and builds still work cold; GitHub storage quotas and eviction can also produce a cold build. Same-repository pull requests can read base/default-branch caches, but their writes are scoped to the PR merge ref and cannot overwrite the default-branch cache. Fork pull requests skip image builds, as described below. See [Docker's GHA cache backend documentation](https://docs.docker.com/build/cache/backends/gha/) and [GitHub's cache access restrictions](https://docs.github.com/en/actions/reference/workflows-and-actions/dependency-caching#restrictions-for-accessing-a-cache).

The image-scan job defaults to a Linux x64 self-hosted runner labeled `docker-large`, with Docker/buildx, network access, and at least 50 GB of free disk space. A standard GitHub-hosted Ubuntu runner has 14 GB storage, which is too small for this build. The workflow skips image builds for fork pull requests; lint and dependency resolution still run on GitHub-hosted runners. For a Team or Enterprise organization that has a larger runner, set the repository variable `IMAGE_SCAN_RUNNER` to the JSON array `["ubuntu-24.04-8core"]`. See [GitHub's larger-runner reference](https://docs.github.com/en/actions/reference/runners/larger-runners) and [runner selection documentation](https://docs.github.com/en/actions/how-tos/write-workflows/choose-where-workflows-run/choose-the-runner-for-a-job).

## Build

Run these commands from this directory. The first build downloads Python packages and the model, so it needs internet access. Both Dockerfiles install the exact Python package versions listed in `requirements.lock`; pip allows up to 600 seconds without network activity and retries failed requests up to 20 times to tolerate large CUDA wheel downloads. `requirements.txt` remains the short list of direct project dependencies. APT uses the live Ubuntu repositories configured in the CUDA base images. The base image digests are pinned, but Ubuntu package versions are not; builds can pick up newer packages over time.

```sh
docker build --pull -f Dockerfile.before -t tf-before .
docker build --pull -f Dockerfile.after -t tf-after .
```

Check that Docker can pass the GPU through to a container:

```sh
nvidia-smi
docker run --rm --gpus all nvidia/cuda:13.2.0-base-ubuntu24.04 nvidia-smi
```

Run each image. The optimized image should load the model from its local baked-in cache and run without downloading the weights:

```sh
docker run --rm --gpus all tf-before
docker run --rm --gpus all tf-after
```

The program prints a `MODEL_READY` line with the chosen device and startup timing before it prints example predictions.

## Measure image size and startup

Record Docker's local image size in bytes for both builds:

```sh
docker image inspect --format='{{.RepoTags}} {{.Size}} bytes' tf-before tf-after
```

This is the local image size reported by Docker; registry transfer size can differ because registry layers are compressed and may be shared. Record the cold start from container creation through model readiness with:

```sh
for image in tf-before tf-after; do
  echo "$image model-ready time"
  /usr/bin/time -f 'container_seconds=%e' docker run --rm --gpus all "$image" --ready-only
done
```

Repeat each measurement at least three times and record the median. `tf-before` downloads model weights on each new container because its cache disappears when the container exits. `tf-after` starts from baked-in weights. Record this as **container-to-model-ready time**, which includes model loading and, for `tf-before`, the network download. The `MODEL_READY startup_seconds` value is the app's own timer; `/usr/bin/time` measures total container runtime through process exit, so keep those as separate metrics.

For a cold-client **image pull** comparison, use separate empty image stores for each pull. Removing a tag with `docker image rm` does not guarantee that shared layers were removed, so a same-engine pull can be warm. Keep image-pull time separate from container-to-model-ready time.

With a local registry running on `localhost:5000` and both current images pushed there, this loop measures three pulls into independent temporary Podman stores. It uses the same host and registry for both images; the registry and host file cache may be warm. The elapsed time includes transfer and local image storage/unpacking. Each pull gets a new directory under `$HOME`; `podman unshare` removes the rootless Podman files after timing, since ordinary `rm` may not have permission to remove them.

```sh
for run in 1 2 3; do
  for image in tf-before tf-after; do
    pull_dir="$(mktemp -d "$HOME/podman-cold-XXXXXX")"
    mkdir -p "$pull_dir/root" "$pull_dir/run"
    if /usr/bin/time -f "$image run=$run pull_seconds=%e" podman \
      --root "$pull_dir/root" \
      --runroot "$pull_dir/run" \
      pull --tls-verify=false "localhost:5000/$image:latest"; then
      pull_status=0
    else
      pull_status=$?
    fi
    podman unshare rm -rf "$pull_dir"
    [ "$pull_status" -eq 0 ] || exit "$pull_status"
  done
done
```

## Image composition and registry transfer size

Run the breakdown script against a locally built image to print Docker's layer history and estimate the major installed components:

```sh
./scripts/image-breakdown.sh tf-after
```

The current `tf-after` image reports 14,264,415,792 bytes (14.264 GB) from `docker image inspect`. Its Docker history layer-size entries sum to about 9.052 GB on this daemon:

| Image component | Approximate size | Measurement |
| --- | ---: | --- |
| CUDA runtime and Ubuntu base layers | 2.817 GB | Docker history layer sizes, including cuDNN |
| Final Ubuntu/Python runtime install | 45.4 MB | Docker history `RUN apt-get install` layer |
| Python environment layer | 5.920 GB | Docker history `COPY /opt/venv` layer |
| Model cache | 268.2 MB | Docker history `COPY /opt/huggingface` layer |
| App and inference user | 65.5 KB | Docker history `COPY app.py` and user setup layers |
| **Total history layer sizes** | **9.052 GB** | Sum of Docker history layer sizes |

The `/opt/venv` layer contains all Python packages in one Docker layer. A directory walk inside the image estimates its main package groups as follows:

| Python environment component | Approximate size | Measurement |
| --- | ---: | --- |
| PyTorch + Triton | 2.246 GB | Installed package directories |
| NVIDIA/CUDA Python wheels | 3.230 GB | Installed package directories |
| Transformers/tokenizers ecosystem | 145 MB | Transformers, tokenizers, Hub, safetensors, and hf-xet directories |
| Remaining virtual environment | 219 MB | Other files under `/opt/venv` |
| **Full `/opt/venv` directory** | **5.840 GB** | File-size walk |
| Model cache | 268 MB | `/opt/huggingface` directory |
| CUDA/NVIDIA Debian packages | 2.583 GB | Sum of `dpkg` `Installed-Size` metadata |

These package-level measures are component estimates from different accounting sources and are not additive with Docker's image-level size. The script prints the commands and directory sizes again for any rebuilt image.

The local image size and Docker history sum are separate Docker measurements. Trivy's checked-in metadata reports 8,988,711,936 bytes (8.989 GB) of scanned layer data for `tf-after`; this is not the registry's compressed layer total. Buildx adds provenance attestations by default, which can make a tag point to an OCI index with child manifests instead of a manifest with top-level `layers` ([Buildx documentation](https://docs.docker.com/build/metadata/attestations/)). For the local HTTP registry used above, select the Linux/amd64 child manifest, then sum its compressed layer blobs:

```sh
for image in tf-before tf-after; do
  ref="localhost:5000/$image:review"
  raw="$(skopeo inspect --tls-verify=false --raw "docker://$ref")" || exit
  digest="$(printf '%s\n' "$raw" | jq -r \
    '[.manifests[]? | select(.platform.os == "linux" and .platform.architecture == "amd64") | .digest] | .[0] // empty')"
  if [ -n "$digest" ]; then
    raw="$(skopeo inspect --tls-verify=false --raw "docker://localhost:5000/$image@$digest")" || exit
  fi
  bytes="$(printf '%s\n' "$raw" | jq -er '[.layers[].size] | add')" || exit
  printf '%s compressed layer bytes: %s\n' "$image" "$bytes"
done
```

This sums all layer blobs referenced by each selected image manifest. A pull may transfer fewer bytes when the host or registry already has shared layers. The published `review` tags in this example are local-registry tags; rerun the command after publishing to the registry whose transfer size you want to report.

Measured from the published `:review` tags on 2026-12-07, the Linux/amd64 manifests contain:

| Image | Compressed layer bytes |
| --- | ---: |
| `tf-before` | 7,131,380,028 |
| `tf-after` | 5,212,851,838 |

These totals sum the compressed layer blobs referenced by each manifest; they exclude the config and manifest objects. The `tf-after` push reused blobs already present from `tf-before`, so bytes transferred during that push were lower. A cold pull into an empty image store may need the full listed layer payload, while existing client or registry layers can reduce transfer.

## Previous prototype measurement

An earlier CPU-only prototype pulled from a registry container running on the same machine. Its observed times were 53.748 seconds for `tf-before` and 6.289 seconds for `tf-after`. The Docker output included `Already exists` layers and `Mounted from tf-before`, so those times were affected by shared or cached layers. They are retained as historical local-registry observations and are **not** a controlled cold-start comparison or a result for the CUDA images above.

## Reproducibility notes

- CUDA base images are pinned to multi-platform manifest-index digests, direct and transitive Python package versions are recorded in `requirements.lock`, and the model is pinned to Hub revision `714eb0fa89d2f80546fda750413ed43d93601a13`. The readable CUDA tags remain in the `FROM` lines, followed by `@sha256:...` to select the immutable image index.
- Docker's build cache reuses layers when their instructions and inputs have not changed; copying requirements before app code in the optimized Dockerfile allows app-only edits to reuse dependency installation. See [Docker build cache optimization](https://docs.docker.com/build/cache/optimize/).
- The optimized Dockerfile uses a [multi-stage build](https://docs.docker.com/build/building/multi-stage/) so the final image uses the CUDA runtime base rather than the larger development base.
- Ubuntu package installs currently use live repositories, not a dated snapshot, because Ubuntu's snapshot service was returning HTTP 503. The archived Trivy reports and performance data were generated with the `20261208T000000Z` snapshot and are historical. Re-enable a snapshot only after its indexes and package URLs are confirmed available. See [Ubuntu's snapshot service guide](https://ubuntu.com/server/docs/how-to/software/snapshot-service/).
- Repeatable dependency selection is limited to the pinned CUDA base image digests, Python package versions, and model revision; APT package versions come from live repositories and can change. `requirements.lock` does not verify Python package artifact hashes, so bit-for-bit identical rebuilds are not guaranteed. Keeping and verifying package hashes is optional additional hardening beyond this project's tested build workflow.
- Run `git log --oneline --decorate --graph` to inspect the project's actual commit history.

## Recorded performance baseline (2026-12-07)

The recorded performance measurements came from images built and run successfully on the Fedora host with GPU access using the earlier `20261201T000000Z` snapshot. They selected CUDA and returned the expected sentiment predictions. Three fresh-container runs were used for the model-ready and total-container medians, and three pulls into separate fresh Podman stores were used for the cold-client pull medians below. These performance measurements remain historical; the round-3 scan images used `20261208T000000Z`, and current builds use live Ubuntu repositories. Performance has not been remeasured under the live-repository setup. Docker's local image size is distinct from the compressed layer payload measured from the published manifests above.

| Image | Local image size | Median app startup (`MODEL_READY`) | Median total container time (`/usr/bin/time`) | Median cold-client pull from local registry |
| --- | ---: | ---: | ---: | ---: |
| `tf-before` | 20,673,855,216 bytes | 55.50 s | 57.66 s | 110.14 s |
| `tf-after` | 14,264,415,792 bytes | 2.71 s | 3.67 s | 76.53 s |

The optimized image is 6,409,439,424 bytes (about 31.0%) smaller. In the latest three-run sample, it reached model-ready about 95.1% sooner by the app timer (55.50 s to 2.71 s), total container time fell about 93.6% (57.66 s to 3.67 s), and cold-client pull time from the local registry fell about 30.5% (110.14 s to 76.53 s). The before app-startup times include a Hugging Face download and vary with network conditions.

The three cold-client pull samples were 103.95, 111.88, and 110.14 seconds for `tf-before`, and 74.84, 78.42, and 76.53 seconds for `tf-after`. Each pull used a newly created Podman storage root, so the Podman image cache did not carry across samples. The local registry and host file cache were warm, and the timings include local image storage and unpacking; they do not represent a cold registry or an internet pull.

## Project checklist

- [x] Compare a CUDA `devel` image with a multi-stage build that uses a CUDA `runtime` image for inference.
- [x] Pin the model revision and package versions used by the builds.
- [x] Build and run both images with NVIDIA GPU access; verify sentiment predictions.
- [x] Record local image sizes and three-run container-to-model-ready medians.
- [x] Compare three cold-client Podman pulls into separate empty stores from the same local registry.
- [x] Pin CUDA base images by digest.
- [x] Lock Python package versions, including transitive dependencies, in `requirements.lock`.
- [x] Verify the requested PyTorch, Transformers, and regex versions are published and resolve the lock in a fresh environment.
- [x] Use Ubuntu's live APT repositories with bounded retries and strict update error handling.
- [x] Run Trivy scans for both images and triage the HIGH/CRITICAL findings.
- [x] Run the optimized image as UID 1001 with `video` and `render` group membership.
- [x] Add Hadolint, dependency resolution, and Trivy CVE budget checks in GitHub Actions.
- [x] Record image layer/package composition and compressed manifest layer sizes; keep the full commit history in Git.
- [x] Make `scripts/scan.sh` report missing images with build commands before running Trivy.
- [x] Document the pinned build inputs and the limits of byte-for-byte reproducibility.
- [x] Record compressed layer payload from the published Linux/amd64 registry manifests.

Optional follow-up: pin Python package artifact hashes and compare independent clean builds if byte-for-byte identical images are required.

## Accomplishment report

On 2026-12-07, I pinned the CUDA base images, Python package versions, model revision, and Ubuntu APT snapshot, then rebuilt both Transformers inference images. Both images ran on the RTX 3050 and returned the expected predictions; the optimized image was about 31% smaller and reached model-ready in a median of 2.71 seconds versus 55.50 seconds for the baseline. I refreshed the report with three-run startup and local-registry pull medians, noting that the pull benchmark used a warm local registry and host cache.

On 2026-12-07, I added the naive-baseline caveat, a CI workflow with a Trivy finding budget, and a clear image preflight in `scan.sh`. I restored the full GitHub commit history on `main` and removed the manual revision-history file. I also recorded Docker layer/package estimates and measured compressed Linux/amd64 layer payloads from the published local-registry manifests.

On 2026-12-08, I moved both Dockerfiles to the `20261208T000000Z` Ubuntu snapshot and explicitly upgraded the APT and OpenSSL packages identified in the round-2 triage. Fresh round-3 scans reported 2,002 HIGH/CRITICAL findings in `tf-before` and none in `tf-after`; round-2 reports remain in `scans/round2/`. CI uses separate Buildx GitHub Actions caches for each image and retains run-specific Trivy reports as artifacts.

On 2026-12-10, Ubuntu's snapshot service returned HTTP 503, so both Dockerfiles were switched to the live Ubuntu repositories already configured in their pinned CUDA base images. The package versions from these repositories can change over time. Pip's timeout and retry limits were increased after a CI build timed out while downloading the 405 MB `nvidia-cublas` wheel from PyPI.
