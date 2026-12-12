# macos-rust

An Apple Silicon macOS (Tahoe / macOS 26) [Tart](https://tart.run) VM image built
for Rust CI/CD workloads, including AWS-LC FIPS builds and macOS code signing
and notarization.

## What's inside

All pinned versions and SHA-256 digests are declared in [`image.env`](image.env)
and verified during provisioning by [`provision.sh`](provision.sh).

| Component | Source | Notes |
|---|---|---|
| Base VM | `ghcr.io/cirruslabs/macos-tahoe-base:latest` | Resolved to an immutable digest at build time; 200 GB sparse APFS disk (recovery partition removed and container grown offline) |
| C/C++ compiler, `git`, `notarytool`, `stapler` | Apple Command Line Tools | Inherited from base image |
| `bash`, `go`, `cmake`, `ninja`, `openssl@3`, `socat` | Homebrew (bottles only) | Release series pinned in `image.env` |
| `rustup`, stable Rust, dated nightly Rust | rustup (SHA-256 verified) | Stable includes `clippy`, `rustfmt`, `llvm-tools`, `wasm32-unknown-unknown`; nightly includes `clippy`, `rustfmt`, `rust-src` |
| `cargo-nextest`, `cargo-about` (`cli`), `cargo-cyclonedx` | crates.io (`--locked`) | `CARGO_INSTALL_ROOT=$HOME/.cargo` exported in `~/.zshenv` so jobs using custom `CARGO_HOME` get instant cache hits |
| `sccache`, `gitlab-runner`, `bao` (OpenBao CLI) | Official releases (SHA-256 verified) | Installed in `/usr/local/bin` |
| `fontTools` | PyPI wheel (`--require-hashes`) | Installed in `~/fonttools` venv |

Each image records its exact build inventory at:
* `/usr/local/share/macos-rust/versions.txt`
* `/usr/local/share/macos-rust/packages.txt`

## Using the image

Tart references accept either a tag **or** a digest (never both). For
reproducible CI pipelines, pin by digest (recorded in the root `README.md` catalog and
the workflow's `image.env` artifact):

```sh
tart clone ghcr.io/<owner>/macos-rust@sha256:<digest> my-build-vm
```

Or pull the rolling tag:

```sh
tart clone ghcr.io/<owner>/macos-rust:latest my-build-vm
```

## How it is built

Unlike container images, `macos-rust` is a Tart VM disk image—yet it builds
entirely on GitHub-hosted `macos-26` (Apple Silicon) runners without nested
virtualization:

1. Reclaims runner SSD headroom by purging unused Xcode bundles and simulator
   runtimes.
2. Pulls `macos-tahoe-base` by digest via `tart`, sets VM hardware specs and a
   200 GB sparse disk, attaches `disk.img` offline (`diskutil image attach`),
   drops the trailing recovery partition, and grows the APFS container offline.
3. Stages the guest's `/opt/homebrew`, `/Users/admin`, and `/usr/local` onto the
   matching host paths (with `DEVELOPER_DIR` pointed at the guest's Command Line
   Tools and `MACOSX_DEPLOYMENT_TARGET` matched to the guest's macOS version),
   runs [`provision.sh`](provision.sh), and executes [`smoke.sh`](smoke.sh)
   (including an end-to-end AWS-LC FIPS probe) inside a clean login `zsh`.
4. Syncs the provisioned trees back into the mounted Data volume via `ditto`
   with ownership enabled, verifies APFS integrity (`diskutil verifyVolume`),
   detaches, and pushes chunked OCI layers directly to GHCR with `tart push`.

## Updating pins

Edit [`image.env`](image.env) (one logical bump per change) and run the
**Build macos-rust** workflow (optionally with `push=false` first to validate
the build and smoke test without publishing).
