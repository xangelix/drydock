# drydock

Automated, layered OCI container and Tart VM golden images built on GitHub Actions and published to GitHub Container Registry (`ghcr.io/xangelix/*`).

## Naming & Architecture

Images use `/` for hierarchy and `-` strictly for multi-word names:

- **Linux CPU tiers:**
  - `arch/*` — generic `x86-64` (runs anywhere)
  - `cachyos/v3/*` — `x86-64-v3` (AVX2 / BMI2)
  - `cachyos/v4/*` — `x86-64-v4` (AVX-512)
  - `cachyos/znver4/*` — AMD Zen 4 optimized (`x86-64-v4` + Zen 4 tuning)
- **Headless Vulkan inference** (`*/vulkan/*`) — minimal runtime bases without an interactive user or AUR helper; upstream inference binaries are compiled once with portable CPU/Vulkan backends and stamped onto all four tiers.
- **Interactive dev & toolchains** (`*/dev/*`, `arch/rocm`) — non-root `tux` user, `base-devel`, Chaotic-AUR, `paru`, Rust toolchains, AMD ROCm + PyTorch, and `code-server`.
- **Windows** (`windows/*`) — 4-tier Server Core LTSC 2025 stack (`base` → `msvc` → `msvc/rust` → `msvc/rust/common`).
- **macOS** (`macos-rust`) — offline-provisioned macOS 26 Apple Silicon Tart VM image pushed as an OCI artifact.

## Quick Start

```bash
# Linux (Podman or Docker)
podman run --rm -it ghcr.io/xangelix/cachyos/znver4/dev/rust:latest

# Vulkan GPU passthrough (llama.cpp)
podman run --rm --device /dev/dri -p 8080:8080 \
  ghcr.io/xangelix/cachyos/znver4/vulkan/llamacpp:latest --help

# Windows (Docker on Windows Server 2025 / Windows 11)
docker run --rm -it ghcr.io/xangelix/windows/msvc/rust/common:latest

# macOS Apple Silicon (Tart)
tart clone ghcr.io/xangelix/macos-rust:latest macos-rust
tart run macos-rust
```

For reproducible CI pipelines, pin images by their full `@sha256:...` digest from the catalog below.

## Portable Setup Scripts

Reusable Arch Linux provisioning scripts live under [`scripts/arch/`](scripts/arch/) and are integrity-checked against [`scripts/SHA256SUMS`](scripts/SHA256SUMS) on every build. See [`scripts/README.md`](scripts/README.md) for standalone usage.

## Build Schedules

| Workflow | Cadence (UTC) | Scope |
| --- | --- | --- |
| [`arch-images.yml`](.github/workflows/arch-images.yml) | Daily at `08:17` | All Arch & CachyOS Linux images |
| [`windows-images.yml`](.github/workflows/windows-images.yml) | Weekly (Sun `08:47`) | 4-tier Windows Server Core stack |
| [`macos-rust.yml`](.github/workflows/macos-rust.yml) | Monthly (1st `08:47`) | Apple Silicon Tart VM image |
| [`catalog.yml`](.github/workflows/catalog.yml) | Daily at `12:17` | Refreshes the live catalog below from GHCR |

## Image Catalog

<!-- CATALOG:START -->
> Auto-updated daily directly from GHCR manifests. Sizes reflect compressed OCI transfer sizes; **Release Tags** lists every tag pointing to the current `:latest` digest.

### Linux — Base Images

Minimal Arch Linux and CachyOS microarchitecture bases (`x86-64`, `x86-64-v3`, `x86-64-v4`, `znver4`).

| Image | Release Tags | Digest | Size | Built |
| --- | --- | --- | ---: | --- |
| [`arch/base`](https://github.com/users/xangelix/packages/container/package/arch%2Fbase) | `latest`, `2026-12-11` | `sha256:4a2c667d9139` | 135.9 MiB | 2026-12-11 |
| [`cachyos/v3/base`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv3%2Fbase) | `latest`, `2026-12-11` | `sha256:17547aefef32` | 235.2 MiB | 2026-12-11 |
| [`cachyos/v4/base`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv4%2Fbase) | `latest`, `2026-12-11` | `sha256:5a127d93a82f` | 234.5 MiB | 2026-12-11 |
| [`cachyos/znver4/base`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fznver4%2Fbase) | `latest`, `2026-12-11` | `sha256:a4ff33bf260f` | 230.5 MiB | 2026-12-11 |

### Linux — Vulkan & Inference

Minimal headless Vulkan runtimes and compile-once inference images (`llama.cpp`, `whisper.cpp`, `transcribe.cpp`, and batch job runner).

| Image | Release Tags | Digest | Size | Built |
| --- | --- | --- | ---: | --- |
| [`arch/vulkan`](https://github.com/users/xangelix/packages/container/package/arch%2Fvulkan) | `latest`, `2026-12-11` | `sha256:beebbe20cd22` | 218.1 MiB | 2026-12-11 |
| [`cachyos/v3/vulkan`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv3%2Fvulkan) | `latest`, `2026-12-11` | `sha256:07cb04954c04` | 312.5 MiB | 2026-12-11 |
| [`cachyos/v4/vulkan`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv4%2Fvulkan) | `latest`, `2026-12-11` | `sha256:6db3616e627d` | 390.4 MiB | 2026-12-11 |
| [`cachyos/znver4/vulkan`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fznver4%2Fvulkan) | `latest`, `2026-12-11` | `sha256:2a29e468d45e` | 389.7 MiB | 2026-12-11 |
| [`arch/vulkan/llamacpp`](https://github.com/users/xangelix/packages/container/package/arch%2Fvulkan%2Fllamacpp) | `latest`, `2026-12-11-cc063c9`, `2026-12-11`, `cc063c9` | `sha256:1ac7e623e3d7` | 252.1 MiB | 2026-12-11 |
| [`cachyos/v3/vulkan/llamacpp`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv3%2Fvulkan%2Fllamacpp) | `latest`, `2026-12-11-cc063c9`, `2026-12-11`, `cc063c9` | `sha256:c75c52018126` | 346.5 MiB | 2026-12-11 |
| [`cachyos/v4/vulkan/llamacpp`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv4%2Fvulkan%2Fllamacpp) | `latest`, `2026-12-11-cc063c9`, `2026-12-11`, `cc063c9` | `sha256:426254aa9c9a` | 424.4 MiB | 2026-12-11 |
| [`cachyos/znver4/vulkan/llamacpp`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fznver4%2Fvulkan%2Fllamacpp) | `latest`, `2026-12-11-cc063c9`, `2026-12-11`, `cc063c9` | `sha256:ca090347fcea` | 423.7 MiB | 2026-12-11 |
| [`arch/vulkan/whispercpp`](https://github.com/users/xangelix/packages/container/package/arch%2Fvulkan%2Fwhispercpp) | `latest`, `2026-12-11-c331e9c`, `2026-12-11`, `c331e9c` | `sha256:01ac88c9d89a` | 240.9 MiB | 2026-12-11 |
| [`cachyos/v3/vulkan/whispercpp`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv3%2Fvulkan%2Fwhispercpp) | `latest`, `2026-12-11-c331e9c`, `2026-12-11`, `c331e9c` | `sha256:e3844c8d8046` | 335.3 MiB | 2026-12-11 |
| [`cachyos/v4/vulkan/whispercpp`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv4%2Fvulkan%2Fwhispercpp) | `latest`, `2026-12-11-c331e9c`, `2026-12-11`, `c331e9c` | `sha256:27389f05a9c6` | 413.2 MiB | 2026-12-11 |
| [`cachyos/znver4/vulkan/whispercpp`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fznver4%2Fvulkan%2Fwhispercpp) | `latest`, `2026-12-11-c331e9c`, `2026-12-11`, `c331e9c` | `sha256:9377a9457b27` | 412.6 MiB | 2026-12-11 |
| [`arch/vulkan/transcribecpp`](https://github.com/users/xangelix/packages/container/package/arch%2Fvulkan%2Ftranscribecpp) | `latest`, `2026-12-11-fcdf11c`, `2026-12-11`, `fcdf11c` | `sha256:784ac5ab50b0` | 242.3 MiB | 2026-12-11 |
| [`cachyos/v3/vulkan/transcribecpp`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv3%2Fvulkan%2Ftranscribecpp) | `latest`, `2026-12-11-fcdf11c`, `2026-12-11`, `fcdf11c` | `sha256:7433f8367472` | 336.8 MiB | 2026-12-11 |
| [`cachyos/v4/vulkan/transcribecpp`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv4%2Fvulkan%2Ftranscribecpp) | `latest`, `2026-12-11-fcdf11c`, `2026-12-11`, `fcdf11c` | `sha256:07bfc79c469d` | 414.6 MiB | 2026-12-11 |
| [`cachyos/znver4/vulkan/transcribecpp`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fznver4%2Fvulkan%2Ftranscribecpp) | `latest`, `2026-12-11-fcdf11c`, `2026-12-11`, `fcdf11c` | `sha256:d3845ee702e0` | 414.0 MiB | 2026-12-11 |
| [`arch/vulkan/transcribecpp/jobs`](https://github.com/users/xangelix/packages/container/package/arch%2Fvulkan%2Ftranscribecpp%2Fjobs) | `latest`, `2026-12-11-87152e0`, `2026-12-11`, `87152e0` | `sha256:7f46946de408` | 406.6 MiB | 2026-12-11 |
| [`cachyos/v3/vulkan/transcribecpp/jobs`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv3%2Fvulkan%2Ftranscribecpp%2Fjobs) | `latest`, `2026-12-11-87152e0`, `2026-12-11`, `87152e0` | `sha256:1efada483f60` | 520.3 MiB | 2026-12-11 |
| [`cachyos/v4/vulkan/transcribecpp/jobs`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv4%2Fvulkan%2Ftranscribecpp%2Fjobs) | `latest`, `2026-12-11-87152e0`, `2026-12-11`, `87152e0` | `sha256:8f2c88fe7262` | 745.5 MiB | 2026-12-11 |
| [`cachyos/znver4/vulkan/transcribecpp/jobs`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fznver4%2Fvulkan%2Ftranscribecpp%2Fjobs) | `latest`, `2026-12-11-87152e0`, `2026-12-11`, `87152e0` | `sha256:137e5919d098` | 746.9 MiB | 2026-12-11 |

### Linux — Dev, ROCm, Rust & IDE

Interactive development environments (`tux` user, `base-devel`, Chaotic-AUR, `paru`), AMD ROCm + PyTorch, Rust toolchains, and `code-server`.

| Image | Release Tags | Digest | Size | Built |
| --- | --- | --- | ---: | --- |
| [`arch/dev`](https://github.com/users/xangelix/packages/container/package/arch%2Fdev) | `latest`, `2026-12-11` | `sha256:b90c248ec231` | 332.5 MiB | 2026-12-11 |
| [`cachyos/v3/dev`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv3%2Fdev) | `latest`, `2026-12-11` | `sha256:03bd3179feed` | 444.8 MiB | 2026-12-11 |
| [`cachyos/v4/dev`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv4%2Fdev) | `latest`, `2026-12-11` | `sha256:a7940be15819` | 632.9 MiB | 2026-12-11 |
| [`cachyos/znver4/dev`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fznver4%2Fdev) | `latest`, `2026-12-11` | `sha256:c6219e1d7123` | 627.4 MiB | 2026-12-11 |
| [`arch/rocm`](https://github.com/users/xangelix/packages/container/package/arch%2Frocm) | `latest`, `2026-12-11` | `sha256:f47e846cfcc3` | 11.49 GiB | 2026-12-11 |
| [`arch/dev/rust`](https://github.com/users/xangelix/packages/container/package/arch%2Fdev%2Frust) | `latest`, `2026-12-11` | `sha256:e28be0033175` | 1.25 GiB | 2026-12-11 |
| [`cachyos/v3/dev/rust`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv3%2Fdev%2Frust) | `latest`, `2026-12-11` | `sha256:f72e5a8ae6b1` | 1.36 GiB | 2026-12-11 |
| [`cachyos/v4/dev/rust`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv4%2Fdev%2Frust) | `latest`, `2026-12-11` | `sha256:08454ee35f4e` | 1.55 GiB | 2026-12-11 |
| [`cachyos/znver4/dev/rust`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fznver4%2Fdev%2Frust) | `latest`, `2026-12-11` | `sha256:4bf7a532ba8a` | 1.54 GiB | 2026-12-11 |
| [`arch/dev/rust-common`](https://github.com/users/xangelix/packages/container/package/arch%2Fdev%2Frust-common) | `latest`, `2026-12-11` | `sha256:ee552d26e8c7` | 2.13 GiB | 2026-12-11 |
| [`cachyos/v3/dev/rust-common`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv3%2Fdev%2Frust-common) | `latest`, `2026-12-11` | `sha256:8b9925c1c947` | 2.24 GiB | 2026-12-11 |
| [`cachyos/v4/dev/rust-common`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv4%2Fdev%2Frust-common) | `latest`, `2026-12-11` | `sha256:960002c92937` | 2.98 GiB | 2026-12-11 |
| [`cachyos/znver4/dev/rust-common`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fznver4%2Fdev%2Frust-common) | `latest`, `2026-12-11` | `sha256:3b4d172d99f3` | 2.95 GiB | 2026-12-11 |
| [`arch/dev/rust-common/code-server`](https://github.com/users/xangelix/packages/container/package/arch%2Fdev%2Frust-common%2Fcode-server) | `latest`, `2026-12-11` | `sha256:daed4c7221cc` | 2.74 GiB | 2026-12-11 |
| [`cachyos/v3/dev/rust-common/code-server`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv3%2Fdev%2Frust-common%2Fcode-server) | `latest`, `2026-12-11` | `sha256:7a5a7286f369` | 2.85 GiB | 2026-12-11 |
| [`cachyos/v4/dev/rust-common/code-server`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv4%2Fdev%2Frust-common%2Fcode-server) | `latest`, `2026-12-11` | `sha256:df98a292ef88` | 3.59 GiB | 2026-12-11 |
| [`cachyos/znver4/dev/rust-common/code-server`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fznver4%2Fdev%2Frust-common%2Fcode-server) | `latest`, `2026-12-11` | `sha256:e6bb8a4ba7cd` | 3.59 GiB | 2026-12-11 |

### Windows — MSVC & Rust (Server Core LTSC 2025)

Layered Windows Server Core LTSC 2025 containers built on `windows-2025`.

| Image | Release Tags | Digest | Size | Built |
| --- | --- | --- | ---: | --- |
| [`windows/base`](https://github.com/users/xangelix/packages/container/package/windows%2Fbase) | `latest`, `2026-12-11-103825c`, `2026-12-11` | `sha256:586e7a13dea0` | 2.59 GiB | 2026-12-11 |
| [`windows/msvc`](https://github.com/users/xangelix/packages/container/package/windows%2Fmsvc) | `latest`, `2026-12-11-103825c`, `2026-12-11` | `sha256:311f160dc44b` | 8.74 GiB | 2026-12-11 |
| [`windows/msvc/rust`](https://github.com/users/xangelix/packages/container/package/windows%2Fmsvc%2Frust) | `latest`, `2026-12-11-103825c`, `2026-12-11` | `sha256:87c0b9ca86a7` | 9.68 GiB | 2026-12-11 |
| [`windows/msvc/rust/common`](https://github.com/users/xangelix/packages/container/package/windows%2Fmsvc%2Frust%2Fcommon) | `latest`, `2026-12-12-086a733`, `2026-12-12` | `sha256:f94907e6ac7a` | 11.04 GiB | 2026-12-12 |

### macOS — Tart VM Images (Apple Silicon)

Offline-provisioned macOS 26 Tart VM images pushed as OCI artifacts (pull with `tart clone`).

| Image | Release Tags | Digest | Size | Built |
| --- | --- | --- | ---: | --- |
| [`macos-rust`](https://github.com/users/xangelix/packages/container/package/macos-rust) | `latest`, `2026-12-11-fd96d1a`, `2026-12-11` | `sha256:c0fb1f8dbc20` | 26.92 GiB | 2026-12-11 |

<details>
<summary>Full pinned digests (SHA-256)</summary>

```text
ghcr.io/xangelix/arch/base@sha256:4a2c667d91390b08b7e07eb7ab5ae5fce262d344ca3490ccbf70a34a471b66a4
ghcr.io/xangelix/cachyos/v3/base@sha256:17547aefef3296f1a34de5ceca2f6fc13b545e18c9858cc2f375e9c7d3735369
ghcr.io/xangelix/cachyos/v4/base@sha256:5a127d93a82f710c1fe608757075201140300eede7f92e904ac26c03eebf7734
ghcr.io/xangelix/cachyos/znver4/base@sha256:a4ff33bf260f742f913ec1fd35b675375c538235bf76af423c07b0f956205f6f
ghcr.io/xangelix/arch/vulkan@sha256:beebbe20cd2263f0984e6581ce8186d0b9d36374076eed546c1d441ff5210203
ghcr.io/xangelix/cachyos/v3/vulkan@sha256:07cb04954c04e96898c0bfc1a01654b8a76ce173a4659bfae5a4f457187a408c
ghcr.io/xangelix/cachyos/v4/vulkan@sha256:6db3616e627d0f4b41f5d674e67068afa934c88fc400224e20b2d8ba36d46dc0
ghcr.io/xangelix/cachyos/znver4/vulkan@sha256:2a29e468d45e77f4a80d0208e7ba13437c9e66187ddc962f3a006dea18599e94
ghcr.io/xangelix/arch/vulkan/llamacpp@sha256:1ac7e623e3d7708eb15c7cc06178a7721e65649562b310edf167c9b0753e463e
ghcr.io/xangelix/cachyos/v3/vulkan/llamacpp@sha256:c75c52018126ce286abd8f3e7ddf286d5ae3ab0fb75e8037407e968caf72c729
ghcr.io/xangelix/cachyos/v4/vulkan/llamacpp@sha256:426254aa9c9a675cf2ccf8a6b5b4a340eda1b04b8d141a0ad76942c33162ac15
ghcr.io/xangelix/cachyos/znver4/vulkan/llamacpp@sha256:ca090347fceab1383ca6b7856c727611017911ad5b46d1e61fefcc28f2a548fa
ghcr.io/xangelix/arch/vulkan/whispercpp@sha256:01ac88c9d89a9b304162df8031370a30ba1df9c58c3d9d8a88215c59439aa36d
ghcr.io/xangelix/cachyos/v3/vulkan/whispercpp@sha256:e3844c8d804644ff1a89b1d391ab3065818fe8674ecb884a351a97b5986379f8
ghcr.io/xangelix/cachyos/v4/vulkan/whispercpp@sha256:27389f05a9c60d9e3fdae5da641bebea9738baa7620a500a01b3efead2470be0
ghcr.io/xangelix/cachyos/znver4/vulkan/whispercpp@sha256:9377a9457b275a744e76f967105b70af0ac049f7f180c0a473d23b479f682409
ghcr.io/xangelix/arch/vulkan/transcribecpp@sha256:784ac5ab50b005e400597edc5f0f5cd146e90863f7acfb4070dfb9af364255df
ghcr.io/xangelix/cachyos/v3/vulkan/transcribecpp@sha256:7433f836747271a8ac91eec547d064e44411efa555c4426b68752257be4e4e71
ghcr.io/xangelix/cachyos/v4/vulkan/transcribecpp@sha256:07bfc79c469d0223e3d1eac8cb276dbe2e02519e5fbea87adcbc855ad460f3b2
ghcr.io/xangelix/cachyos/znver4/vulkan/transcribecpp@sha256:d3845ee702e017cc9a6ca30c7765f323eb59a41f8b971c8617e9fe57eef2609e
ghcr.io/xangelix/arch/vulkan/transcribecpp/jobs@sha256:7f46946de4084ae39cb2a0f8e3a0e2b4dae811f5385749e1d4e1f8e194cd3bd3
ghcr.io/xangelix/cachyos/v3/vulkan/transcribecpp/jobs@sha256:1efada483f607fb9c2bd0ebc8791f54889bbb08ef65f3c1ae055bb7898b3a510
ghcr.io/xangelix/cachyos/v4/vulkan/transcribecpp/jobs@sha256:8f2c88fe726201d99afde193e11fbcbad96cfe9f812431d73542412ef09a17b6
ghcr.io/xangelix/cachyos/znver4/vulkan/transcribecpp/jobs@sha256:137e5919d098f8f31a4363703e9e83c9ad575cff3b55073f441011749fc22bdb
ghcr.io/xangelix/arch/dev@sha256:b90c248ec231a8b6c88d31a14731da7aa4fb819c79ae6967b7e996aaddc806f2
ghcr.io/xangelix/cachyos/v3/dev@sha256:03bd3179feed42535f2a2895e9225e0cdd92c18cd6caf7f2940c199659a4b2d1
ghcr.io/xangelix/cachyos/v4/dev@sha256:a7940be1581980c2ad6c8a13da71d1f96a4d4da72d2dfc3cfffe02d38191f374
ghcr.io/xangelix/cachyos/znver4/dev@sha256:c6219e1d712383556fd0b91f5aac686a89295f6e0df7c23518684d8c275ba377
ghcr.io/xangelix/arch/rocm@sha256:f47e846cfcc3a93f9387f1a99029b926271aecac7e8e5e96add0615ddb4a991a
ghcr.io/xangelix/arch/dev/rust@sha256:e28be0033175860a209c027d0770261179ed4cbb8963d85f762008dad37765cf
ghcr.io/xangelix/cachyos/v3/dev/rust@sha256:f72e5a8ae6b15436cd6f55bd42618a8caeeb20aa749e4c74d475bc1ca95dcf7e
ghcr.io/xangelix/cachyos/v4/dev/rust@sha256:08454ee35f4e67d5b0f4fba2483e0f8bebd4a092c415bbcdcfcd710aa2c9d393
ghcr.io/xangelix/cachyos/znver4/dev/rust@sha256:4bf7a532ba8a9f8086365e8c9ad46ebd09128a1ecbd85763d1682076c78dae14
ghcr.io/xangelix/arch/dev/rust-common@sha256:ee552d26e8c7f50252e3406ba279cac190fe19085b8b21ec95f368e270de8961
ghcr.io/xangelix/cachyos/v3/dev/rust-common@sha256:8b9925c1c947c5899e9c4b2f3db68208e810333391250b6e9f0f6c3d15e3520d
ghcr.io/xangelix/cachyos/v4/dev/rust-common@sha256:960002c92937eef3d0e791366df00b62de6cd4642f59baa692f6c633997627c3
ghcr.io/xangelix/cachyos/znver4/dev/rust-common@sha256:3b4d172d99f340a5d3c77f77b2562aa65907a0412f98949861f520cc2085e194
ghcr.io/xangelix/arch/dev/rust-common/code-server@sha256:daed4c7221ccbb97dc70db4c13fed787fc354029000efef88dec45231134f516
ghcr.io/xangelix/cachyos/v3/dev/rust-common/code-server@sha256:7a5a7286f369c3cc521d456d7f4720c9205305e9ddf72bb78e2219aaa7f9063c
ghcr.io/xangelix/cachyos/v4/dev/rust-common/code-server@sha256:df98a292ef88073fb2551fd1ffaa72424266522e0838c2faa47945dd4b54cedd
ghcr.io/xangelix/cachyos/znver4/dev/rust-common/code-server@sha256:e6bb8a4ba7cd83c9acb2061d87d53157f7feddddeb7414bf56e4bdca7855a50b
ghcr.io/xangelix/windows/base@sha256:586e7a13dea02b55a6be018b7ab207f7af77593d24cc9b39a107b8152ffbcde4
ghcr.io/xangelix/windows/msvc@sha256:311f160dc44bcb738b823d6c14f3f11f302d85a1d2bea601873d0d4458ca9c6a
ghcr.io/xangelix/windows/msvc/rust@sha256:87c0b9ca86a7d9c4e865e1462b8956fa7f9e2149b597d99918da62e4c0fd33b9
ghcr.io/xangelix/windows/msvc/rust/common@sha256:f94907e6ac7a5fee3bb2f2bb3dad4eb0b9b024f4de16c167916f5e049654e6ed
ghcr.io/xangelix/macos-rust@sha256:c0fb1f8dbc207a7c9d9d2bc9db842d64c383c0a408790e5c1eddefd33f5f3512
```

</details>
<!-- CATALOG:END -->

## License

Dual-licensed under [MIT](LICENSE-MIT) or [Apache-2.0](LICENSE-APACHE), at your option.
