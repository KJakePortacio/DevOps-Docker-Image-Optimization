# GPU Inference Docker Image Optimization

This project compares two ways to package a small Hugging Face Transformers sentiment model for NVIDIA GPU inference.

## What the two images demonstrate

| | Before (`Dockerfile.before`) | After (`Dockerfile.after`) |
| --- | --- | --- |
| CUDA base | `nvidia/cuda:13.2.0-cudnn-devel-ubuntu24.04` | CUDA `devel` for building, `runtime` for the final stage |
| Dependencies | Copies the application before installing dependencies | Installs pinned dependencies before copying application code, so source edits can reuse the dependency layer |
| Model weights | Downloaded from Hugging Face each time a fresh container starts | Downloaded during the image build and included in the image |
| CUDA toolkit tools | Kept in the final image | Development tools are left in the build stage |

The optimized image deliberately bakes the small model into the image to make startup independent of Hugging Face availability. This increases the image by the model's weight size, but avoids downloading weights at runtime. Mounting a persistent Hugging Face cache is another option when images should stay smaller and hosts can retain model files. Lazy image pulling can defer fetching image layers, but requires a compatible snapshotter and is not configured in this project. See [Hugging Face model cache documentation](https://huggingface.co/docs/transformers/v4.57.1/en/installation) and [Docker lazy pulling](https://docs.docker.com/engine/storage/containerd/).

## CUDA and image choice

Both Dockerfiles use CUDA 13.2 with PyTorch 2.15.0. The `devel` base includes development components for building CUDA extensions; the final runtime image does not need those tools for this inference app. NVIDIA publishes versioned [CUDA runtime and devel image tags](https://hub.docker.com/r/nvidia/cuda/tags?name=13.2.0-ubuntu24.04), and PyTorch documents its [CUDA build compatibility](https://github.com/pytorch/pytorch/blob/main/RELEASE.md). The host needs a working NVIDIA driver and NVIDIA Container Toolkit. The application checks `torch.cuda.is_available()`, moves the model and inputs to CUDA when available, and prints the selected device.

## Build

Run these commands from this directory. The first build downloads Python packages and the model, so it needs internet access.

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

For a cold **image pull** comparison, use the same registry and network but a fresh Docker engine or VM for each image. Removing a tag with `docker image rm` does not guarantee that shared layers were removed, so a same-engine pull can be warm. Keep image-pull time separate from container-to-model-ready time.

## Previous prototype measurement

An earlier CPU-only prototype pulled from a registry container running on the same machine. Its observed times were 53.748 seconds for `tf-before` and 6.289 seconds for `tf-after`. The Docker output included `Already exists` layers and `Mounted from tf-before`, so those times were affected by shared or cached layers. They are retained as historical local-registry observations and are **not** a controlled cold-start comparison or a result for the CUDA images above.

## Reproducibility notes

- CUDA base tags are versioned, PyTorch and Transformers versions are pinned, and the model is pinned to Hub revision `714eb0fa89d2f80546fda750413ed43d93601a13`.
- Docker's build cache reuses layers when their instructions and inputs have not changed; copying requirements before app code in the optimized Dockerfile allows app-only edits to reuse dependency installation. See [Docker build cache optimization](https://docs.docker.com/build/cache/optimize/).
- The optimized Dockerfile uses a [multi-stage build](https://docs.docker.com/build/building/multi-stage/) so the final image uses the CUDA runtime base rather than the larger development base.
- The base image is tagged by version, but not by digest. For byte-for-byte reproducible rebuilds, pin each base image by its published digest and lock transitive Python dependencies as well.

## Current status

Both CUDA images have been run successfully on the Fedora host with GPU access, and both returned the expected sentiment predictions. Docker-reported local image sizes show that the after image is 6,409,483,296 bytes (about 31.0%) smaller in this measurement. Three fresh-container runs were used for the timing medians below. The before image downloads weights from Hugging Face for each run, while the after image loads its baked-in weights. These are container-to-model-ready measurements, not cold image-pull measurements. Docker's local image size is not the same as compressed registry transfer size.

| Image | Local image size | Median app startup (`MODEL_READY`) | Median total container time (`/usr/bin/time`) |
| --- | ---: | ---: | ---: |
| `tf-before` | 20,673,816,434 bytes | 30.98 s | 32.37 s |
| `tf-after` | 14,264,333,138 bytes | 2.60 s | 3.59 s |

In this three-run sample, the optimized image reached model-ready about 91.6% sooner by the app timer (30.98 s to 2.60 s). Total container time fell about 88.9% (32.37 s to 3.59 s). The before timings include a network fetch from Hugging Face and can vary with network conditions; run more trials for a stronger benchmark. A controlled cold image-pull comparison has not been measured yet.

## Project checklist

- [x] Compare a CUDA `devel` image with a multi-stage build that uses a CUDA `runtime` image for inference.
- [x] Pin the model revision and package versions used by the builds.
- [x] Build and run both images with NVIDIA GPU access; verify sentiment predictions.
- [x] Record local image sizes and three-run container-to-model-ready medians.
- [ ] Measure cold image-pull time on a clean Docker engine or VM.
- [ ] Pin CUDA base images by digest and lock transitive Python dependencies for stricter rebuild reproducibility.

## Accomplishment report

Today, I configured NVIDIA GPU support on Fedora and confirmed that both Transformers inference images run on the RTX 3050. I compared the images and found that the optimized image was about 31% smaller and reached model-ready in a median of 2.60 seconds, compared with 30.98 seconds for the baseline. I documented the build and benchmark process, including that the baseline downloads model weights at startup while the optimized image includes them in the image.
