#!/bin/bash
# images/macos-rust/provision.sh — declarative provisioning recipe for macos-rust.
#
# Structured like a Containerfile: sources pinned inputs from image.env, installs
# Homebrew packages, Rust toolchains, Cargo CLI tools, standalone binaries, Python
# tooling, and shell configuration, then writes /usr/local/share/macos-rust/
# {versions,packages}.txt and asserts every pin matches what was installed.
#
# Supports both offline APFS provisioning (when GUEST_DATA_MOUNT is set by
# scripts/build-tart-image.sh) and live in-VM provisioning.
# Compatible with macOS /bin/bash 3.2.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=images/macos-rust/image.env
. "${HERE}/image.env"

BASE_REF="${1:?usage: provision.sh BASE_REF TAG REVISION}"
TAG="${2:?usage: provision.sh BASE_REF TAG REVISION}"
REVISION="${3:?usage: provision.sh BASE_REF TAG REVISION}"

# Offline-mode context (optional; empty when running inside a booted VM).
GUEST_DATA_MOUNT="${GUEST_DATA_MOUNT:-}"
GUEST_MACOS_VERSION="${GUEST_MACOS_VERSION:-}"
GUEST_MACOS_BUILD="${GUEST_MACOS_BUILD:-}"
GUEST_RECOVERY_STATE="${GUEST_RECOVERY_STATE:-}"

say() { echo "==> provision: $*" >&2; }
fail() {
    echo "provision: FAILED: $*" >&2
    exit 1
}
first_line() { sed -n 1p; }

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

fetch() {
    local url="$1" sha256="$2" dest="$3"
    curl --proto '=https' --tlsv1.2 -fsSL --retry 5 -o "${dest}" "${url}"
    printf '%s  %s\n' "${sha256}" "${dest}" | shasum -a 256 -c - >/dev/null ||
        fail "${url}: SHA-256 does not match pinned ${sha256}"
}

# Use a clean PATH so runner-specific tool directories cannot leak into the image.
export PATH="/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

# ---- 1. Homebrew packages (bottles only) ----
say "Homebrew: bash, go, cmake, ninja, openssl@3, socat"
eval "$(/opt/homebrew/bin/brew shellenv)"
export HOMEBREW_NO_AUTO_UPDATE=1 \
       HOMEBREW_NO_INSTALL_CLEANUP=1 \
       HOMEBREW_NO_ANALYTICS=1 \
       HOMEBREW_NO_ENV_HINTS=1

brew update
brew install bash go cmake ninja openssl@3 socat

# Remove Homebrew's unpinned gitlab-runner if present in the base image so
# /opt/homebrew/bin does not shadow our pinned binary in /usr/local/bin.
if brew list --formula gitlab-runner >/dev/null 2>&1; then
    brew uninstall --ignore-dependencies gitlab-runner
fi

# Verify every requested formula was poured from a prebuilt bottle (not compiled
# against host headers).
brew info --json=v2 bash go cmake ninja openssl@3 socat | /usr/bin/python3 -c '
import json, sys
data = json.load(sys.stdin)
bad = []
for f in data.get("formulae", []):
    installed = f.get("installed") or []
    if not installed or not installed[-1].get("poured_from_bottle", False):
        bad.append(f.get("name", "?"))
if bad:
    sys.stderr.write("Homebrew formulae not poured from bottles: " + ", ".join(bad) + "\n")
    sys.exit(1)
'

# Verify Command Line Tools are available (from guest CLT when DEVELOPER_DIR is set).
xcode-select -p

# ---- 2. Rust toolchains (pinned rustup, stable + nightly) ----
say "Rust: rustup ${RUSTUP_VERSION}, stable ${RUST_STABLE}, nightly ${RUST_NIGHTLY}"
fetch "https://static.rust-lang.org/rustup/archive/${RUSTUP_VERSION}/aarch64-apple-darwin/rustup-init" \
    "${RUSTUP_INIT_SHA256}" "${WORK}/rustup-init"
chmod 0755 "${WORK}/rustup-init"
"${WORK}/rustup-init" -y --default-toolchain none --profile minimal

RUSTUP="${HOME}/.cargo/bin/rustup"
CARGO="${HOME}/.cargo/bin/cargo"
"${RUSTUP}" set auto-self-update disable
"${RUSTUP}" toolchain install "${RUST_STABLE}" --profile minimal \
    --component clippy,rustfmt,llvm-tools --target wasm32-unknown-unknown
"${RUSTUP}" toolchain install "${RUST_NIGHTLY}" --profile minimal \
    --component clippy,rustfmt,rust-src
"${RUSTUP}" default "${RUST_STABLE}"

# ---- 3. Cargo CLI tools (built from crates.io, --locked) ----
say "Cargo tools: nextest ${NEXTEST_VERSION}, cargo-about ${CARGO_ABOUT_VERSION}, cargo-cyclonedx ${CARGO_CYCLONEDX_VERSION}"
"${CARGO}" install --locked cargo-nextest --version "${NEXTEST_VERSION}"
"${CARGO}" install --locked cargo-about --version "${CARGO_ABOUT_VERSION}" --features cli
"${CARGO}" install --locked cargo-cyclonedx --version "${CARGO_CYCLONEDX_VERSION}"
# Keep .crates.toml / .crates2.json so downstream `cargo install` detects preinstalled tools.
rm -rf "${HOME}/.cargo/registry" "${HOME}/.cargo/git"

# ---- 4. Standalone binaries (/usr/local/bin, SHA-256 verified) ----
sudo -n mkdir -p /usr/local/bin

say "sccache ${SCCACHE_VERSION}"
sccache_dir="sccache-v${SCCACHE_VERSION}-aarch64-apple-darwin"
fetch "https://github.com/mozilla/sccache/releases/download/v${SCCACHE_VERSION}/${sccache_dir}.tar.gz" \
    "${SCCACHE_SHA256}" "${WORK}/sccache.tar.gz"
tar -xzf "${WORK}/sccache.tar.gz" -C "${WORK}" "${sccache_dir}/sccache"
sudo -n install -m 0755 "${WORK}/${sccache_dir}/sccache" /usr/local/bin/sccache

say "gitlab-runner ${GITLAB_RUNNER_VERSION}"
fetch "https://gitlab-runner-downloads.s3.amazonaws.com/v${GITLAB_RUNNER_VERSION}/binaries/gitlab-runner-darwin-arm64" \
    "${GITLAB_RUNNER_SHA256}" "${WORK}/gitlab-runner"
sudo -n install -m 0755 "${WORK}/gitlab-runner" /usr/local/bin/gitlab-runner

say "OpenBao CLI ${OPENBAO_VERSION}"
openbao_asset="openbao_${OPENBAO_VERSION}_darwin_arm64.tar.gz"
fetch "https://github.com/openbao/openbao/releases/download/v${OPENBAO_VERSION}/${openbao_asset}" \
    "${OPENBAO_SHA256}" "${WORK}/${openbao_asset}"
tar -xzf "${WORK}/${openbao_asset}" -C "${WORK}" bao
sudo -n install -m 0755 "${WORK}/bao" /usr/local/bin/bao

# ---- 5. Python tooling (fontTools venv at ~/fonttools) ----
say "fontTools ${FONTTOOLS_VERSION} in ~/fonttools"
job_python="$(command -v python3)"
"${job_python}" -m venv "${HOME}/fonttools"
printf 'fonttools==%s --hash=sha256:%s\n' "${FONTTOOLS_VERSION}" "${FONTTOOLS_SHA256}" >"${WORK}/fonttools.txt"
PIP_DISABLE_PIP_VERSION_CHECK=1 "${HOME}/fonttools/bin/pip" install --quiet --no-cache-dir \
    --require-hashes --only-binary :all: --no-deps -r "${WORK}/fonttools.txt"

# ---- 6. Shell environment & guest defaults ----
say "Shell environment (~/.zshenv, git credential helper, cache cleanup)"
if [ -n "${GUEST_DATA_MOUNT}" ]; then
    admin_plist="${GUEST_DATA_MOUNT}/private/var/db/dslocal/nodes/Default/users/admin.plist"
    sudo -n test -r "${admin_plist}" || fail "missing guest user record: ${admin_plist}"
    login_shell="$(sudo -n /usr/bin/plutil -extract shell.0 raw -o - "${admin_plist}")"
else
    login_shell="$(dscl . -read "/Users/$(id -un)" UserShell | awk '{ print $2 }')"
fi
[ "${login_shell}" = /bin/zsh ] ||
    fail "guest login shell is \"${login_shell}\", expected /bin/zsh"

if ! grep -q 'macos-rust-env' "${HOME}/.zshenv" 2>/dev/null; then
    cat >>"${HOME}/.zshenv" <<'EOF'
export PATH="/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:$PATH"  # macos-rust-env
export CARGO_INSTALL_ROOT="$HOME/.cargo"  # macos-rust-env
EOF
fi

# Disable macOS Keychain credential helper (unreachable in headless SSH sessions).
git config --global --replace-all credential.helper ""

# Disable Spotlight indexing of build trees.
if [ -n "${GUEST_DATA_MOUNT}" ]; then
    sudo -n touch "${GUEST_DATA_MOUNT}/.metadata_never_index"
else
    sudo -n mdutil -a -i off || true
fi

brew cleanup --prune=all
rm -rf "${HOME}/Library/Caches/Homebrew" "${HOME}/Library/Caches/pip"

# ---- 7. Image inventory (/usr/local/share/macos-rust/) ----
say "Writing /usr/local/share/macos-rust/{versions,packages}.txt"

apple_clang() {
    clang -dM -E -x c /dev/null | awk '
        $2 == "__clang_major__" { a = $3 }
        $2 == "__clang_minor__" { b = $3 }
        $2 == "__clang_patchlevel__" { c = $3 }
        $2 == "__apple_build_version__" { d = $3 }
        END { if (d == "") exit 1; printf "AppleClang %s.%s.%s.%s\n", a, b, c, d }'
}

strip_mount() {
    if [ -n "${GUEST_DATA_MOUNT}" ]; then
        local p="$1"
        p="${p#"/private${GUEST_DATA_MOUNT}"}"
        p="${p#"${GUEST_DATA_MOUNT}"}"
        printf '%s\n' "${p}"
    else
        printf '%s\n' "$1"
    fi
}

if [ -n "${GUEST_DATA_MOUNT}" ]; then
    v_macos="${GUEST_MACOS_VERSION} (${GUEST_MACOS_BUILD})"
    clt_receipt="${GUEST_DATA_MOUNT}/private/var/db/receipts/com.apple.pkg.CLTools_Executables.plist"
    if [ -r "${clt_receipt}" ]; then
        v_clt="$(/usr/bin/plutil -extract PackageVersion raw -o - "${clt_receipt}")"
    else
        v_clt="$(pkgutil --volume "${GUEST_DATA_MOUNT}" --pkg-info=com.apple.pkg.CLTools_Executables | awk '/^version:/ { print $2 }')"
    fi
    v_disk="$(df -k "${GUEST_DATA_MOUNT}" | awk 'NR == 2 { printf "%.0f GB", $2 * 1024 / 1e9 }')"
    v_recovery="${GUEST_RECOVERY_STATE:-deleted}"
else
    v_macos="$(sw_vers -productVersion) ($(sw_vers -buildVersion))"
    v_clt="$(pkgutil --pkg-info=com.apple.pkg.CLTools_Executables | awk '/^version:/ { print $2 }')"
    v_disk="$(df -k / | awk 'NR == 2 { printf "%.0f GB", $2 * 1024 / 1e9 }')"
    v_recovery="unknown"
    store="$(diskutil list physical | awk '$2 == "Apple_APFS" { print $NF }')"
    case "${store}" in
    disk[0-9]*s[0-9]*)
        v_recovery="deleted"
        if diskutil list "${store%s*}" | awk '$2 == "Apple_APFS_Recovery" { found = 1 } END { exit !found }'; then
            v_recovery="present"
        fi
        ;;
    esac
fi

brew_bin="$(brew --prefix)/bin"
# shellcheck disable=SC2016
v_bash="$("${brew_bin}/bash" -c 'echo "${BASH_VERSINFO[0]}.${BASH_VERSINFO[1]}.${BASH_VERSINFO[2]}"')"
v_go="$("${brew_bin}/go" version | awk '{ sub(/^go/, "", $3); print $3 }')"
v_cmake="$("${brew_bin}/cmake" --version | first_line | awk '{ print $3 }')"
v_ninja="$("${brew_bin}/ninja" --version)"
v_openssl="$("$(brew --prefix openssl@3)/bin/openssl" version | awk '{ print $2 }')"
v_rust_stable="$("${RUSTUP}" run "${RUST_STABLE}" rustc --version)"
v_rust_nightly="$("${RUSTUP}" run "${RUST_NIGHTLY}" rustc --version)"
v_nextest="$("${HOME}/.cargo/bin/cargo-nextest" nextest --version | first_line | awk '{ print $2 }')"
v_about="$("${HOME}/.cargo/bin/cargo-about" --version | first_line | awk '{ print $2 }')"
v_cyclonedx="$("${CARGO}" cyclonedx --version | first_line | awk '{ print $2 }')"
v_sccache="$(/usr/local/bin/sccache --version | first_line | awk '{ print $2 }')"
v_runner="$(/usr/local/bin/gitlab-runner --version | awk '/^Version:/ { print $2 }')"
v_openbao="$(/usr/local/bin/bao version | first_line | awk '{ sub(/^v/, "", $2); print $2 }')"
v_python="$("${job_python}" -c 'import platform; print(platform.python_version())')"
v_fonttools="$("${HOME}/fonttools/bin/python" -c 'import fontTools; print(fontTools.version)')"
v_socat="$("${brew_bin}/socat" -V | awk '$1 == "socat" && $2 == "version" { print $3 }')"

{
    echo "image=macos-rust"
    echo "tag=${TAG}"
    echo "revision=${REVISION}"
    echo "base=${BASE_REF}"
    echo "built=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "macos=${v_macos}"
    echo "command_line_tools=${v_clt}"
    echo "apple_clang=$(apple_clang)"
    echo "clang=$(clang --version | first_line)"
    echo "notarytool=$(strip_mount "$(xcrun --find notarytool)")"
    echo "stapler=$(strip_mount "$(xcrun --find stapler)")"
    echo "homebrew=$(brew --version | first_line | awk '{ print $2 }')"
    echo "bash=${v_bash}"
    echo "go=${v_go}"
    echo "cmake=${v_cmake}"
    echo "ninja=${v_ninja}"
    echo "openssl=${v_openssl}"
    echo "rustup=$("${RUSTUP}" --version 2>/dev/null | first_line | awk '{ print $2 }')"
    echo "rust_stable=${v_rust_stable}"
    echo "rust_nightly=${v_rust_nightly}"
    echo "cargo_nextest=${v_nextest}"
    echo "cargo_about=${v_about}"
    echo "cargo_cyclonedx=${v_cyclonedx}"
    echo "sccache=${v_sccache}"
    echo "gitlab_runner=${v_runner}"
    echo "openbao=${v_openbao}"
    echo "python3=${job_python} ${v_python}"
    echo "fonttools=${v_fonttools}"
    echo "socat=${v_socat}"
    echo "disk=${v_disk}"
    echo "recovery_partition=${v_recovery}"
} >"${WORK}/versions.txt"

{
    echo "# Homebrew formulae"
    brew list --formula --versions
    echo "# Homebrew casks"
    brew list --cask --versions
    echo "# Installer receipts (pkgutil)"
    if [ -n "${GUEST_DATA_MOUNT}" ]; then
        /usr/bin/python3 - "${GUEST_DATA_MOUNT}/private/var/db/receipts" <<'PY'
import glob, os, plistlib, sys
receipts_dir = sys.argv[1]
for path in sorted(glob.glob(os.path.join(receipts_dir, "*.plist"))):
    pkg = os.path.basename(path)[:-6]
    try:
        with open(path, "rb") as f:
            ver = plistlib.load(f).get("PackageVersion", "unknown")
    except Exception:
        ver = "unknown"
    print(f"{pkg} {ver}")
PY
    else
        pkgutil --pkgs | sort | while read -r pkg; do
            ver="$(pkgutil --pkg-info "${pkg}" 2>/dev/null | awk '/^version:/ { print $2 }' || true)"
            printf '%s %s\n' "${pkg}" "${ver:-unknown}"
        done
    fi
    echo "# rustup toolchains"
    "${RUSTUP}" toolchain list
    echo "# cargo installs"
    "${CARGO}" install --list
} >"${WORK}/packages.txt"

sudo -n mkdir -p /usr/local/share/macos-rust
sudo -n install -m 0644 "${WORK}/versions.txt" "${WORK}/packages.txt" /usr/local/share/macos-rust/
cat /usr/local/share/macos-rust/versions.txt

# ---- 8. Pin assertions ----
bad=0
pin() {
    if [ "$2" != "$3" ]; then
        echo "provision: $1 is \"$3\"; pinned \"$2\"" >&2
        bad=1
    fi
}
series() {
    case "$3" in
    "$2" | "$2".*) ;;
    *)
        echo "provision: Homebrew installed $1 $3, outside pinned series $2" >&2
        bad=1
        ;;
    esac
}

case "${v_rust_stable}" in "rustc ${RUST_STABLE} "*) ;; *) pin rust_stable "rustc ${RUST_STABLE}" "${v_rust_stable}" ;; esac
case "${v_rust_nightly}" in "rustc "*-nightly*) ;; *) pin rust_nightly "a nightly rustc" "${v_rust_nightly}" ;; esac
pin default_toolchain "${RUST_STABLE}" "$("${RUSTUP}" default | awk '{ sub(/-aarch64-apple-darwin$/, "", $1); print $1 }')"
pin cargo-nextest "${NEXTEST_VERSION}" "${v_nextest}"
pin cargo-about "${CARGO_ABOUT_VERSION}" "${v_about}"
pin cargo-cyclonedx "${CARGO_CYCLONEDX_VERSION}" "${v_cyclonedx}"
pin sccache "${SCCACHE_VERSION}" "${v_sccache}"
pin gitlab-runner "${GITLAB_RUNNER_VERSION}" "${v_runner}"
pin openbao "${OPENBAO_VERSION}" "${v_openbao}"
pin fonttools "${FONTTOOLS_VERSION}" "${v_fonttools}"
series bash "${BASH_SERIES}" "${v_bash}"
series go "${GO_SERIES}" "${v_go}"
series cmake "${CMAKE_SERIES}" "${v_cmake}"
series ninja "${NINJA_SERIES}" "${v_ninja}"

[ "${bad}" = 0 ] || fail "one or more installed versions disagree with image.env"
say "all pins verified"
