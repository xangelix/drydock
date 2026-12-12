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
| [`arch/base`](https://github.com/users/xangelix/packages/container/package/arch%2Fbase) | `latest`, `2026-12-12` | `sha256:baf550cb81cf` | 135.9 MiB | 2026-12-12 |
| [`cachyos/v3/base`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv3%2Fbase) | `latest`, `2026-12-12` | `sha256:2ec3a3944d9a` | 235.2 MiB | 2026-12-12 |
| [`cachyos/v4/base`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv4%2Fbase) | `latest`, `2026-12-12` | `sha256:56e566f8f04b` | 234.5 MiB | 2026-12-12 |
| [`cachyos/znver4/base`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fznver4%2Fbase) | `latest`, `2026-12-12` | `sha256:df59fd9482ea` | 230.5 MiB | 2026-12-12 |

### Linux — Vulkan & Inference

Minimal headless Vulkan runtimes and compile-once inference images (`llama.cpp`, `whisper.cpp`, `transcribe.cpp`, and batch job runner).

| Image | Release Tags | Digest | Size | Built |
| --- | --- | --- | ---: | --- |
| [`arch/vulkan`](https://github.com/users/xangelix/packages/container/package/arch%2Fvulkan) | `latest`, `2026-12-12` | `sha256:1c92c83d91be` | 218.2 MiB | 2026-12-12 |
| [`cachyos/v3/vulkan`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv3%2Fvulkan) | `latest`, `2026-12-12` | `sha256:ea36087091d0` | 312.5 MiB | 2026-12-12 |
| [`cachyos/v4/vulkan`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv4%2Fvulkan) | `latest`, `2026-12-12` | `sha256:eff68b9d72a7` | 339.5 MiB | 2026-12-12 |
| [`cachyos/znver4/vulkan`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fznver4%2Fvulkan) | `latest`, `2026-12-12` | `sha256:251effca9bc2` | 338.5 MiB | 2026-12-12 |
| [`arch/vulkan/llamacpp`](https://github.com/users/xangelix/packages/container/package/arch%2Fvulkan%2Fllamacpp) | `latest`, `2026-12-12-87fc32a`, `2026-12-12`, `87fc32a` | `sha256:57a21d70e14c` | 252.4 MiB | 2026-12-12 |
| [`cachyos/v3/vulkan/llamacpp`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv3%2Fvulkan%2Fllamacpp) | `latest`, `2026-12-12-87fc32a`, `2026-12-12`, `87fc32a` | `sha256:f2982e9c30f3` | 346.7 MiB | 2026-12-12 |
| [`cachyos/v4/vulkan/llamacpp`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv4%2Fvulkan%2Fllamacpp) | `latest`, `2026-12-12-87fc32a`, `2026-12-12`, `87fc32a` | `sha256:97b139bf66ac` | 373.7 MiB | 2026-12-12 |
| [`cachyos/znver4/vulkan/llamacpp`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fznver4%2Fvulkan%2Fllamacpp) | `latest`, `2026-12-12-87fc32a`, `2026-12-12`, `87fc32a` | `sha256:0d9d2c294004` | 372.7 MiB | 2026-12-12 |
| [`arch/vulkan/whispercpp`](https://github.com/users/xangelix/packages/container/package/arch%2Fvulkan%2Fwhispercpp) | `latest`, `2026-12-12-c331e9c`, `2026-12-12`, `c331e9c` | `sha256:a611ff8a871e` | 241.0 MiB | 2026-12-12 |
| [`cachyos/v3/vulkan/whispercpp`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv3%2Fvulkan%2Fwhispercpp) | `latest`, `2026-12-12-c331e9c`, `2026-12-12`, `c331e9c` | `sha256:afa59598b273` | 335.3 MiB | 2026-12-12 |
| [`cachyos/v4/vulkan/whispercpp`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv4%2Fvulkan%2Fwhispercpp) | `latest`, `2026-12-12-c331e9c`, `2026-12-12`, `c331e9c` | `sha256:f0805cf3c112` | 362.3 MiB | 2026-12-12 |
| [`cachyos/znver4/vulkan/whispercpp`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fznver4%2Fvulkan%2Fwhispercpp) | `latest`, `2026-12-12-c331e9c`, `2026-12-12`, `c331e9c` | `sha256:8fa5116a29ec` | 361.3 MiB | 2026-12-12 |
| [`arch/vulkan/transcribecpp`](https://github.com/users/xangelix/packages/container/package/arch%2Fvulkan%2Ftranscribecpp) | `latest`, `2026-12-12-fcdf11c`, `2026-12-12`, `fcdf11c` | `sha256:d8c4f028800d` | 242.4 MiB | 2026-12-12 |
| [`cachyos/v3/vulkan/transcribecpp`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv3%2Fvulkan%2Ftranscribecpp) | `latest`, `2026-12-12-fcdf11c`, `2026-12-12`, `fcdf11c` | `sha256:44d896c577f8` | 336.8 MiB | 2026-12-12 |
| [`cachyos/v4/vulkan/transcribecpp`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv4%2Fvulkan%2Ftranscribecpp) | `latest`, `2026-12-12-fcdf11c`, `2026-12-12`, `fcdf11c` | `sha256:d8a41b0db051` | 363.7 MiB | 2026-12-12 |
| [`cachyos/znver4/vulkan/transcribecpp`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fznver4%2Fvulkan%2Ftranscribecpp) | `latest`, `2026-12-12-fcdf11c`, `2026-12-12`, `fcdf11c` | `sha256:1f4ffca6c9d1` | 362.8 MiB | 2026-12-12 |
| [`arch/vulkan/transcribecpp/jobs`](https://github.com/users/xangelix/packages/container/package/arch%2Fvulkan%2Ftranscribecpp%2Fjobs) | `latest`, `2026-12-12-87152e0`, `2026-12-12`, `87152e0` | `sha256:3e223e083e2d` | 406.7 MiB | 2026-12-12 |
| [`cachyos/v3/vulkan/transcribecpp/jobs`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv3%2Fvulkan%2Ftranscribecpp%2Fjobs) | `latest`, `2026-12-12-87152e0`, `2026-12-12`, `87152e0` | `sha256:0f204f8b6417` | 520.3 MiB | 2026-12-12 |
| [`cachyos/v4/vulkan/transcribecpp/jobs`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv4%2Fvulkan%2Ftranscribecpp%2Fjobs) | `latest`, `2026-12-12-87152e0`, `2026-12-12`, `87152e0` | `sha256:05488a9e7f47` | 694.4 MiB | 2026-12-12 |
| [`cachyos/znver4/vulkan/transcribecpp/jobs`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fznver4%2Fvulkan%2Ftranscribecpp%2Fjobs) | `latest`, `2026-12-12-87152e0`, `2026-12-12`, `87152e0` | `sha256:6f200023b30b` | 693.7 MiB | 2026-12-12 |

### Linux — Dev, ROCm, Rust & IDE

Interactive development environments (`tux` user, `base-devel`, Chaotic-AUR, `paru`), AMD ROCm + PyTorch, Rust toolchains, and `code-server`.

| Image | Release Tags | Digest | Size | Built |
| --- | --- | --- | ---: | --- |
| [`arch/dev`](https://github.com/users/xangelix/packages/container/package/arch%2Fdev) | `latest`, `2026-12-12` | `sha256:7d1f843895bb` | 332.5 MiB | 2026-12-12 |
| [`cachyos/v3/dev`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv3%2Fdev) | `latest`, `2026-12-12` | `sha256:c61748d3510f` | 444.8 MiB | 2026-12-12 |
| [`cachyos/v4/dev`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv4%2Fdev) | `latest`, `2026-12-12` | `sha256:eed2cd53b9ca` | 633.0 MiB | 2026-12-12 |
| [`cachyos/znver4/dev`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fznver4%2Fdev) | `latest`, `2026-12-12` | `sha256:a17227ebbace` | 627.4 MiB | 2026-12-12 |
| [`arch/rocm`](https://github.com/users/xangelix/packages/container/package/arch%2Frocm) | `latest`, `2026-12-12` | `sha256:2ac101644810` | 11.67 GiB | 2026-12-12 |
| [`arch/dev/rust`](https://github.com/users/xangelix/packages/container/package/arch%2Fdev%2Frust) | `latest`, `2026-12-12` | `sha256:59cc60eac76d` | 1.25 GiB | 2026-12-12 |
| [`cachyos/v3/dev/rust`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv3%2Fdev%2Frust) | `latest`, `2026-12-12` | `sha256:eea9505cb2aa` | 1.36 GiB | 2026-12-12 |
| [`cachyos/v4/dev/rust`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv4%2Fdev%2Frust) | `latest`, `2026-12-12` | `sha256:78b61000b473` | 1.55 GiB | 2026-12-12 |
| [`cachyos/znver4/dev/rust`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fznver4%2Fdev%2Frust) | `latest`, `2026-12-12` | `sha256:5f57f761a70a` | 1.54 GiB | 2026-12-12 |
| [`arch/dev/rust-common`](https://github.com/users/xangelix/packages/container/package/arch%2Fdev%2Frust-common) | `latest`, `2026-12-12` | `sha256:808c6d9dfdba` | 2.13 GiB | 2026-12-12 |
| [`cachyos/v3/dev/rust-common`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv3%2Fdev%2Frust-common) | `latest`, `2026-12-12` | `sha256:f882990582c5` | 2.24 GiB | 2026-12-12 |
| [`cachyos/v4/dev/rust-common`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv4%2Fdev%2Frust-common) | `latest`, `2026-12-12` | `sha256:699fff69b92a` | 2.81 GiB | 2026-12-12 |
| [`cachyos/znver4/dev/rust-common`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fznver4%2Fdev%2Frust-common) | `latest`, `2026-12-12` | `sha256:dda02efc207d` | 2.80 GiB | 2026-12-12 |
| [`arch/dev/rust-common/code-server`](https://github.com/users/xangelix/packages/container/package/arch%2Fdev%2Frust-common%2Fcode-server) | `latest`, `2026-12-12` | `sha256:02438b94c192` | 2.74 GiB | 2026-12-12 |
| [`cachyos/v3/dev/rust-common/code-server`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv3%2Fdev%2Frust-common%2Fcode-server) | `latest`, `2026-12-12` | `sha256:986c7b977974` | 2.85 GiB | 2026-12-12 |
| [`cachyos/v4/dev/rust-common/code-server`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fv4%2Fdev%2Frust-common%2Fcode-server) | `latest`, `2026-12-12` | `sha256:25e2b1d8951f` | 3.42 GiB | 2026-12-12 |
| [`cachyos/znver4/dev/rust-common/code-server`](https://github.com/users/xangelix/packages/container/package/cachyos%2Fznver4%2Fdev%2Frust-common%2Fcode-server) | `latest`, `2026-12-12` | `sha256:3922eb3afb46` | 3.42 GiB | 2026-12-12 |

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
ghcr.io/xangelix/arch/base@sha256:baf550cb81cfab27668b626bcb96c7d466528d25f06b814514d155a2508a3057
ghcr.io/xangelix/cachyos/v3/base@sha256:2ec3a3944d9acf52d751c59862b6573c7b5eda0f929d4d28f01f81aba73744fb
ghcr.io/xangelix/cachyos/v4/base@sha256:56e566f8f04b74ab75cd3476996c4c1eb7f36c67ed01e6847e964903319e8b44
ghcr.io/xangelix/cachyos/znver4/base@sha256:df59fd9482ea3ae29dbed8a4656b6cb5d74d269081fbf768e79f8953ae3f8589
ghcr.io/xangelix/arch/vulkan@sha256:1c92c83d91bebb94e6fdccb3527a0ffe530b2cd84349caec7b0978847b6383ae
ghcr.io/xangelix/cachyos/v3/vulkan@sha256:ea36087091d065c762856d1aa3b2e2ea7387d88c5c5660fd191e7195ccbb9545
ghcr.io/xangelix/cachyos/v4/vulkan@sha256:eff68b9d72a741ae5def52c3ef8c9b35ae662c848c7686b287b7dda192e27cc3
ghcr.io/xangelix/cachyos/znver4/vulkan@sha256:251effca9bc2afb48a0e408bbe611a66beba6cd148cb9fe612bd6aa8e88e0a9d
ghcr.io/xangelix/arch/vulkan/llamacpp@sha256:57a21d70e14c7cae2d72713428be3953bb0fb1b6f1e9c32b9d16a2935c470e25
ghcr.io/xangelix/cachyos/v3/vulkan/llamacpp@sha256:f2982e9c30f3d831f06c309f214932d2646eff5a0982225c9a334f59990fe436
ghcr.io/xangelix/cachyos/v4/vulkan/llamacpp@sha256:97b139bf66ac9a36da597b5b986ce9ee41c489adf0249ee4c445bf1dd7f3d348
ghcr.io/xangelix/cachyos/znver4/vulkan/llamacpp@sha256:0d9d2c294004f20bc5e4994d9281db81247e005627e20cfbe50e663170fbd8d7
ghcr.io/xangelix/arch/vulkan/whispercpp@sha256:a611ff8a871ec754e9ac95b93b7f558d91e04e1bb4ef14a8eb2613a376d8985e
ghcr.io/xangelix/cachyos/v3/vulkan/whispercpp@sha256:afa59598b273fb202a11c17c10678d2e669d9a2a1266c73e32e77ab07b607a83
ghcr.io/xangelix/cachyos/v4/vulkan/whispercpp@sha256:f0805cf3c1124556e0ce537f1f8e60219d16b7c7b552b961738f781afc81d254
ghcr.io/xangelix/cachyos/znver4/vulkan/whispercpp@sha256:8fa5116a29ec54147e99df478695ba96844a9abcf9fc31b813844d16a8d6efb2
ghcr.io/xangelix/arch/vulkan/transcribecpp@sha256:d8c4f028800d2794d19dd8b1a299b7aecf9b994d81109e071532c3f3bb5715ec
ghcr.io/xangelix/cachyos/v3/vulkan/transcribecpp@sha256:44d896c577f88f6f8031bed33af608fa282fee88ac5d3f2cf7869027419f580d
ghcr.io/xangelix/cachyos/v4/vulkan/transcribecpp@sha256:d8a41b0db051535f35651376ff9a4680e5d04580570739effcf170cee42913d6
ghcr.io/xangelix/cachyos/znver4/vulkan/transcribecpp@sha256:1f4ffca6c9d17fe6a7e11b1729c170fee0a816ae5620a80574a32a4cc057d6c6
ghcr.io/xangelix/arch/vulkan/transcribecpp/jobs@sha256:3e223e083e2d6c3fd7d53bee5a64fd54fd2185a691e428d698ee98e7ec0935c8
ghcr.io/xangelix/cachyos/v3/vulkan/transcribecpp/jobs@sha256:0f204f8b6417ea89445b4ad8c1427857fdba55d4b6adb67e5c356c53475dd18b
ghcr.io/xangelix/cachyos/v4/vulkan/transcribecpp/jobs@sha256:05488a9e7f4772e293bdc3ab0bdd77068d805d2ad3ad18631a6c6926ff7fbb2d
ghcr.io/xangelix/cachyos/znver4/vulkan/transcribecpp/jobs@sha256:6f200023b30b015a2362b8f2c124ba418167b2fbe93b3727cc0800b44fbc53d3
ghcr.io/xangelix/arch/dev@sha256:7d1f843895bbd714c296004281d97a818516960a4b7ee63a4875da0521b33b04
ghcr.io/xangelix/cachyos/v3/dev@sha256:c61748d3510fd482322f0b45d6c0b19bb03b70ac550bf90d6395213557a5a6be
ghcr.io/xangelix/cachyos/v4/dev@sha256:eed2cd53b9cab14d2652e5091daaa3cc703b2039722046a26751f555e0bfec7c
ghcr.io/xangelix/cachyos/znver4/dev@sha256:a17227ebbacee11c84b5dcd0c26472533011ffc137156d39d15be518ef629bdd
ghcr.io/xangelix/arch/rocm@sha256:2ac101644810f9b9ecf0f856881dc1564b577b74417a0c59542c5f14a4f49112
ghcr.io/xangelix/arch/dev/rust@sha256:59cc60eac76dd657edf10e55691f329c298513458362e272523848cb8e36230b
ghcr.io/xangelix/cachyos/v3/dev/rust@sha256:eea9505cb2aa8bfb0e4d827ca776cd93d09cf15697c9415b3c1b44acbb04ca07
ghcr.io/xangelix/cachyos/v4/dev/rust@sha256:78b61000b473ec558b2cd2698b762318948cccfab398dff2d1d676cb776f3161
ghcr.io/xangelix/cachyos/znver4/dev/rust@sha256:5f57f761a70a383197049534b216192f6555b65b2bb351ed3f56cfbb58786ab0
ghcr.io/xangelix/arch/dev/rust-common@sha256:808c6d9dfdbaba058a921e4443fd010ff3b42b9d00f9d9ee5741319e5f585b4d
ghcr.io/xangelix/cachyos/v3/dev/rust-common@sha256:f882990582c5a8168ba40819b81647e5cf0544db0c536085f73bafc83c8d188a
ghcr.io/xangelix/cachyos/v4/dev/rust-common@sha256:699fff69b92a5b6c5c2a1e4e6fd620bb26bfa24a3340f3012b30927ec14555d7
ghcr.io/xangelix/cachyos/znver4/dev/rust-common@sha256:dda02efc207db2f27e1a16eedb671f32510f1576df1b1b2749dbbf98c2ccfc55
ghcr.io/xangelix/arch/dev/rust-common/code-server@sha256:02438b94c192c26acbf0f9eef9ed83bc114be2808598a710165c544145dedbd3
ghcr.io/xangelix/cachyos/v3/dev/rust-common/code-server@sha256:986c7b9779746b2b3320b72f7466cbd1a2795b2d98d69ca021653698604f2770
ghcr.io/xangelix/cachyos/v4/dev/rust-common/code-server@sha256:25e2b1d8951f424b94975b08af6de6412bffef5ace415645ba574575a773b674
ghcr.io/xangelix/cachyos/znver4/dev/rust-common/code-server@sha256:3922eb3afb46d92d506dba9d3a9e9269403647090a04b82956fd88e1d22bf66b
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
