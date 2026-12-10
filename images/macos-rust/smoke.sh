#!/bin/bash
# images/macos-rust/smoke.sh — end-to-end verification for macos-rust.
#
# Invoked from a clean login zsh session (matching how Tart CI executors run job
# scripts): verifies shell startup (~/.zshenv), PATH resolution, every recorded
# tool version, Apple signing/notarization tools, C/C++/Rust compilation,
# instant `cargo install` cache hits with a custom CARGO_HOME, fontTools venv
# import via PYTHONPATH, and an AWS-LC FIPS build & self-test.
# Compatible with macOS /bin/bash 3.2.
set -euo pipefail

PROBE_DIR="${1:?usage: smoke.sh PROBE_DIR}"
VERSIONS=/usr/local/share/macos-rust/versions.txt
PACKAGES=/usr/local/share/macos-rust/packages.txt

fail() {
    echo "smoke: FAILED: $*" >&2
    exit 1
}
first_line() { sed -n 1p; }
recorded() { awk -v k="$1" 'index($0, k "=") == 1 { print substr($0, length(k) + 2); exit }' "${VERSIONS}"; }
same() {
    if [ "$2" = "$3" ]; then
        echo "ok: $1 $3"
    else
        fail "$1 is \"$3\", recorded \"$2\""
    fi
}

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

echo "== image records"
[ -s "${VERSIONS}" ] || fail "${VERSIONS} is missing or empty"
[ -s "${PACKAGES}" ] || fail "${PACKAGES} is missing or empty"
cat "${VERSIONS}"

echo "== login shell and PATH resolution"
parent="$(ps -o command= -p "${PPID}")"
echo "started by: ${parent}"
case "${parent}" in *zsh*) ;; *) fail "parent shell is \"${parent}\", expected zsh" ;; esac

for tool in brew bash go cmake ninja clang git rustup cargo cargo-nextest cargo-about cargo-cyclonedx sccache gitlab-runner bao socat python3; do
    printf '%s: %s\n' "${tool}" "$(command -v "${tool}" || echo MISSING)"
done

brew_bin="$(brew --prefix)/bin"
same "bash on PATH" "${brew_bin}/bash" "$(command -v bash)"
same "go on PATH" "${brew_bin}/go" "$(command -v go)"
same "cmake on PATH" "${brew_bin}/cmake" "$(command -v cmake)"
same "ninja on PATH" "${brew_bin}/ninja" "$(command -v ninja)"
same "cargo on PATH" "${HOME}/.cargo/bin/cargo" "$(command -v cargo)"
same "cargo-nextest on PATH" "${HOME}/.cargo/bin/cargo-nextest" "$(command -v cargo-nextest)"
same "sccache on PATH" /usr/local/bin/sccache "$(command -v sccache)"
same "gitlab-runner on PATH" /usr/local/bin/gitlab-runner "$(command -v gitlab-runner)"
same "bao on PATH" /usr/local/bin/bao "$(command -v bao)"
same "socat on PATH" "${brew_bin}/socat" "$(command -v socat)"
same "python3 on PATH" "$(recorded python3 | awk '{ print $1 }')" "$(command -v python3)"
same "CARGO_INSTALL_ROOT" "${HOME}/.cargo" "${CARGO_INSTALL_ROOT:-}"

echo "== recorded versions"
# shellcheck disable=SC2016
same bash "$(recorded bash)" "$(bash -c 'echo "${BASH_VERSINFO[0]}.${BASH_VERSINFO[1]}.${BASH_VERSINFO[2]}"')"
same go "$(recorded go)" "$(go version | awk '{ sub(/^go/, "", $3); print $3 }')"
same cmake "$(recorded cmake)" "$(cmake --version | first_line | awk '{ print $3 }')"
same ninja "$(recorded ninja)" "$(ninja --version)"
same "rustc (default)" "$(recorded rust_stable)" "$(rustc --version)"
same "rustc (nightly)" "$(recorded rust_nightly)" "$(rustup run "$(rustup toolchain list | awk '/^nightly-/ && !n++ { print $1 }')" rustc --version)"
rustup component list --installed | grep -x 'llvm-tools-aarch64-apple-darwin' >/dev/null || fail "default toolchain lacks llvm-tools"
rustup target list --installed | grep -x 'wasm32-unknown-unknown' >/dev/null || fail "default toolchain lacks wasm32-unknown-unknown"
same cargo-nextest "$(recorded cargo_nextest)" "$(cargo nextest --version | first_line | awk '{ print $2 }')"
same cargo-about "$(recorded cargo_about)" "$(cargo-about --version | first_line | awk '{ print $2 }')"
same cargo-cyclonedx "$(recorded cargo_cyclonedx)" "$(cargo cyclonedx --version | first_line | awk '{ print $2 }')"
same sccache "$(recorded sccache)" "$(sccache --version | first_line | awk '{ print $2 }')"
same gitlab-runner "$(recorded gitlab_runner)" "$(gitlab-runner --version | awk '/^Version:/ { print $2 }')"
same openbao "$(recorded openbao)" "$(bao version | first_line | awk '{ sub(/^v/, "", $2); print $2 }')"
same socat "$(recorded socat)" "$(socat -V | awk '$1 == "socat" && $2 == "version" { print $3 }')"

echo "== Apple Command Line Tools, signing, and notarization"
xcode-select -p
clang --version | first_line
for tool in notarytool stapler; do
    path="$(xcrun --find "${tool}")" || fail "xcrun could not find ${tool}"
    [ -x "${path}" ] || fail "${tool} (${path}) is not executable"
    echo "ok: ${tool} ${path}"
done
xcrun notarytool --version
for tool in codesign pkgbuild productbuild hdiutil; do
    command -v "${tool}" >/dev/null || fail "missing ${tool}"
done
echo "ok: codesign, pkgbuild, productbuild, hdiutil"

echo "== C and C++ compile and run"
cd "${WORK}"
printf '#include <stdio.h>\nint main(void) { puts("c ok"); return 0; }\n' >t.c
cc -O2 t.c -o t-c && ./t-c
printf '#include <span>\n#include <cstdio>\nint main() { int a[2] = {1, 2}; std::span<int> s(a); std::puts(s.size() == 2 ? "c++20 ok" : "?"); }\n' >t.cc
c++ -std=c++20 t.cc -o t-cxx && ./t-cxx

# Simulate a CI job setting its own CARGO_HOME while inheriting CARGO_INSTALL_ROOT.
export CARGO_HOME="${WORK}/cargo-home"

echo "== preinstalled cargo tools return immediately"
check_installed() {
    local crate="$1" version="$2"
    shift 2
    cargo install --locked "${crate}" --version "${version}" "$@" >"${WORK}/install.log" 2>&1 ||
        { cat "${WORK}/install.log"; fail "cargo install ${crate} ${version} failed"; }
    if grep -q 'Compiling' "${WORK}/install.log" || ! grep -q 'is already installed' "${WORK}/install.log"; then
        cat "${WORK}/install.log"
        fail "cargo install ${crate} ${version} did not hit preinstalled record"
    fi
    echo "ok: ${crate} ${version} is already installed"
}
check_installed cargo-nextest "$(recorded cargo_nextest)"
check_installed cargo-about "$(recorded cargo_about)" --features cli
check_installed cargo-cyclonedx "$(recorded cargo_cyclonedx)"

echo "== fontTools venv and PYTHONPATH import"
same "venv python" "$(python3 -c 'import sys; print(sys.version)')" "$("${HOME}/fonttools/bin/python" -c 'import sys; print(sys.version)')"
"${HOME}/fonttools/bin/pip" install --no-index --quiet "fonttools==$(recorded fonttools)" ||
    fail "fontTools $(recorded fonttools) missing from ~/fonttools"
same "fontTools via PYTHONPATH" "$(recorded fonttools)" "$(
    PYTHONPATH="$("${HOME}/fonttools/bin/python" -c 'import sysconfig; print(sysconfig.get_paths()["purelib"])')" \
        python3 -c 'from fontTools import subset; import fontTools; print(fontTools.version)'
)"

echo "== Rust compile and run"
cargo new --quiet --vcs none --bin "${WORK}/hello"
(cd "${WORK}/hello" && cargo run --quiet --offline)

echo "== AWS-LC FIPS probe"
export MACOSX_DEPLOYMENT_TARGET=11.0 \
       GOTOOLCHAIN=local \
       GOCACHE="${WORK}/go-cache" \
       GOPATH="${WORK}/go"

probe_copy="${WORK}/fips-probe"
/usr/bin/ditto "${PROBE_DIR}" "${probe_copy}"
cd "${probe_copy}"
cargo fetch --locked
cargo build --release --locked --offline --message-format=json-render-diagnostics >"${WORK}/build.json"
answer="$(cargo run --release --locked --offline --quiet)"
echo "${answer}"
case "${answer}" in
"fips-probe: AWS-LC FIPS "*", FIPS mode 1, SHA-256 known answer ok") ;;
*) fail "FIPS probe did not report FIPS mode 1" ;;
esac

out_dir="$(grep '"reason":"build-script-executed"' "${WORK}/build.json" | grep '#aws-lc-fips-sys@' |
    sed -n 's/.*"out_dir":"\([^"]*\)".*/\1/p' | first_line)"
[ -n "${out_dir}" ] || fail "missing build-script-executed output for aws-lc-fips-sys"
cache="${out_dir}/build/CMakeCache.txt"
[ -s "${cache}" ] || fail "missing CMakeCache.txt at ${cache}"
grep -E '^CMAKE_C_COMPILER:' "${cache}"
grep -E '^CMAKE_COMMAND:[A-Z]+=/opt/homebrew/' "${cache}" || fail "FIPS module was not configured by Homebrew CMake"
grep -E '^GO_EXECUTABLE:[A-Z]+=/opt/homebrew/' "${cache}" || fail "FIPS module did not use Homebrew Go"
compiler_file="$(find "${out_dir}/build/CMakeFiles" -name CMakeCCompiler.cmake | first_line)"
[ -n "${compiler_file}" ] || fail "missing CMakeCCompiler.cmake"
module_compiler="$(awk -F'"' '/^set\(CMAKE_C_COMPILER_ID / { id = $2 } /^set\(CMAKE_C_COMPILER_VERSION / { v = $2 } END { print id " " v }' "${compiler_file}")"
same "FIPS module C compiler" "$(recorded apple_clang)" "${module_compiler}"

echo "smoke: passed"
