#!/usr/bin/env sh
set -eu

sudo pacman -Syu --noconfirm rustup

mkdir -p "${HOME}/.cargo"
cat <<'EOF' > "${HOME}/.cargo/config.toml"
[target.x86_64-unknown-linux-gnu]
rustflags = ["--cfg", "reqwest_unstable"]

[target.wasm32-unknown-unknown]
rustflags = [
    "--cfg=web_sys_unstable_apis",
    "--cfg=reqwest_unstable",
    "--cfg", "getrandom_backend=\"wasm_js\"",
    "-C", "target-feature=+atomics,+bulk-memory,+mutable-globals",
    "-C", "link-arg=--shared-memory",
    "-C", "link-arg=--max-memory=2147418112",
    "-C", "link-arg=--import-memory",
    "-C", "link-arg=--export=__heap_base",
    "-C", "link-arg=--export=__wasm_init_tls",
    "-C", "link-arg=--export=__tls_size",
    "-C", "link-arg=--export=__tls_align",
    "-C", "link-arg=--export=__tls_base"
]

[build]
rustflags = ["--cfg", "reqwest_unstable"]

[net]
git-fetch-with-cli = true

[unstable]
build-std = ["panic_abort", "std"]
EOF
