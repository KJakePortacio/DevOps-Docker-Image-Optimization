# GPU Inference Docker Image Optimization

## Report

### Objective

Compare a basic Transformers container with an image that uses better layer caching and a multi-stage build, and review image-size and startup considerations for GPU inference.

### What was implemented

- `Dockerfile.before` installs PyTorch and Transformers after copying the whole build context.
- `Dockerfile.after` installs dependencies in a build stage, copies the virtual environment into a smaller runtime stage, and copies the application after the dependency layer. This lets Docker reuse the dependency layer when only `app.py` changes.
- `app.py` loads a DistilBERT sentiment model and prints two example predictions and timing information.

### Pull-time observation

The recorded run pulled both images from a Docker Registry container running locally on the same machine:

| Image | Recorded pull time |
| --- | ---: |
| `tf-before` | 53.748 seconds |
| `tf-after` | 6.289 seconds |

These are **local-registry pull times from one run**, not a controlled cold-start benchmark. The output reports layers as `Already exists` and says layers were `Mounted from tf-before`, which indicates reuse between the images and/or in the local Docker image store. The timings are useful as an observation, but they do not isolate the effect of the Dockerfile changes. Image sizes were not recorded, so this run does not yet show a measured size reduction.

### Findings and research notes

**CUDA base images.** This experiment does not currently use a CUDA image. `Dockerfile.after` starts from `python:3.12-slim` and installs PyTorch from the CPU-only wheel index. The app also leaves the model and tensors on CPU. For a GPU version, select compatible CUDA and PyTorch versions, use an NVIDIA CUDA runtime image for deployment, and run with NVIDIA Container Toolkit GPU access (for example, `docker run --gpus all ...`). NVIDIA's `devel` images add development components such as headers and `nvcc`; use them when compiling CUDA code or extensions. A runtime image is generally the smaller choice when those tools are not needed. See [NVIDIA CUDA image guidance](https://docs.nvidia.com/datascience/deployment/26.10/guides/rapids-docker-with-cuda/index.html).

**Layer caching.** Docker reuses layers when their instructions and inputs have not changed. Copying the dependency manifest and installing packages before copying frequently changed source files helps avoid reinstalling dependencies after an application-only edit. See [Docker build cache optimization](https://docs.docker.com/build/cache/optimize/).

**Multi-stage builds.** The `after` Dockerfile uses a build stage for dependency setup and copies only the virtual environment into the final stage. This pattern keeps build-only files out of the final image. See [Docker multi-stage builds](https://docs.docker.com/build/building/multi-stage/).

**Model weights.** `app.py` downloads the model when it starts. Hugging Face caches downloaded models, but the current container does not persist that cache outside the container. The main choices are:

- **Bake weights into the image:** predictable offline startup, at the cost of a larger image and slower image transfer when weights change.
- **Mount a persistent model cache:** keeps weights outside the application image and avoids repeat downloads on a host with a warm cache; manage the cache path and model revision explicitly.
- **Lazy-pull weights or image layers:** can reduce the data needed before a workload starts, but requires supporting infrastructure. Docker documents lazy image pulling with compatible containerd snapshotters such as stargz and nydus. This experiment does not configure or measure lazy pulling. See [Hugging Face model cache](https://huggingface.co/docs/transformers/v4.57.1/en/installation) and [Docker lazy pulling](https://docs.docker.com/engine/storage/containerd/).

### Conclusion

The `after` Dockerfile demonstrates improved dependency-layer reuse and a multi-stage structure. The recorded pull time was lower for `tf-after` in this local run, but shared and cached layers affect the result. A CUDA-enabled image, recorded image sizes, a pinned model revision, and isolated pull and application-readiness measurements are still needed for a reproducible GPU optimization comparison.

## Reproduce the current builds

Run these commands from the directory containing the Dockerfiles (the `tf-demo` directory in this workspace):

```sh
docker build -f Dockerfile.before -t tf-before .
docker build -f Dockerfile.after -t tf-after .
```

Run the example and print each image's local size in bytes:

```sh
docker run --rm tf-before
docker run --rm tf-after
docker image inspect --format='{{.RepoTags}} {{.Size}} bytes' tf-before tf-after
```

The first run of the application needs network access to download the model. These commands reproduce the current CPU example; they do not constitute a GPU test or a cold-start benchmark.

## Reproduce the recorded local-registry pull procedure

The following sequence reflects the local-registry approach used for the recorded timings. It is included for repeatability, but **its results should be reported as local-registry pull times**. Since the registry and Docker daemon are on the same machine and layers can be shared or cached, it is not a clean cold-pull comparison.

```sh
docker run -d -p 5000:5000 --name registry registry:2
docker tag tf-before localhost:5000/tf-before
docker tag tf-after localhost:5000/tf-after
docker push localhost:5000/tf-before
docker push localhost:5000/tf-after
docker rmi localhost:5000/tf-before tf-before
docker rmi localhost:5000/tf-after tf-after
time docker pull localhost:5000/tf-before
time docker pull localhost:5000/tf-after
```

For a controlled cold-pull comparison, pull each image into a fresh Docker engine or VM and use the same registry, host, network, and conditions for both. Separately measure application readiness from container start until the model is loaded; the current app downloads weights at startup, so network and cache state will affect that time.

## Current limitations

- The “after” image is CPU-only; it does not satisfy the GPU/CUDA part of the assignment yet.
- The model ID is pinned, but its Hub revision is not, so future downloads may not reproduce exactly the same model files.
- The app is a short inference script that exits, not a long-running inference service.
- The provided evidence has pull times but no before/after image-size measurements or controlled model-ready times.
