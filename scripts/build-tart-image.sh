#!/bin/bash
# scripts/build-tart-image.sh — reusable offline-APFS Tart VM image builder.
#
# Builds a macOS Tart OCI image entirely on an Apple Silicon macOS runner without
# nested virtualization: pulls the base VM image via Tart, grows APFS offline,
# stages the guest Data-volume directories onto their literal host paths, runs
# the image's provision.sh and smoke.sh, syncs back with ditto + ownership
# enabled, verifies APFS integrity, and pushes chunked OCI layers to GHCR.
#
# Usage:
#   scripts/build-tart-image.sh <image_name> <tag> [registry_image_ref]
#
# Optional environment variables:
#   BASE_IMAGE_OVERRIDE  Override BASE_IMAGE from images/<image_name>/image.env
#   RECLAIM_DISK         true/false (default: false) — purge unused Xcode/simulators on CI runners
#   PROBE_ONLY           true/false (default: false) — run 5-point offline APFS probe and exit
#   PUSH                 true/false (default: true when registry_image_ref is set)
#   EXTRA_TAGS           Space-separated additional tags to push alongside <tag>
#   OUT_DIR              Output directory for artifacts (default: ./<image_name>-out)
#   REVISION             Git commit SHA recorded in versions.txt
#   REGISTRY_USER        OCI registry username for push & digest verification
#   REGISTRY_PASS        OCI registry token/password for push & digest verification
#
# Compatible with macOS /bin/bash 3.2.
set -euo pipefail

[ "$#" -ge 2 ] && [ "$#" -le 3 ] || {
    echo "usage: $0 <image_name> <tag> [registry_image_ref]" >&2
    exit 2
}

IMAGE_NAME="$1"
TAG="$2"
IMAGE_REF="${3:-}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
IMAGE_DIR="${REPO_ROOT}/images/${IMAGE_NAME}"

[ -r "${IMAGE_DIR}/image.env" ] || { echo "missing ${IMAGE_DIR}/image.env" >&2; exit 1; }
[ -r "${IMAGE_DIR}/provision.sh" ] || { echo "missing ${IMAGE_DIR}/provision.sh" >&2; exit 1; }

# shellcheck disable=SC1090
. "${IMAGE_DIR}/image.env"

BASE_IMAGE="${BASE_IMAGE_OVERRIDE:-${BASE_IMAGE:?BASE_IMAGE must be set in image.env}}"
VM_CPU="${VM_CPU:-10}"
VM_MEMORY_MB="${VM_MEMORY_MB:-12288}"
VM_DISK_GB="${VM_DISK_GB:-200}"

RECLAIM_DISK="${RECLAIM_DISK:-false}"
PROBE_ONLY="${PROBE_ONLY:-false}"
PUSH="${PUSH:-true}"
EXTRA_TAGS="${EXTRA_TAGS:-}"
OUT_DIR="${OUT_DIR:-${PWD}/${IMAGE_NAME}-out}"
REVISION="${REVISION:-$(git -C "${REPO_ROOT}" rev-parse HEAD 2>/dev/null || echo unknown)}"
TART_HOME="${TART_HOME:-${HOME}/.tart}"
RUNNER_HOME="${HOME}"

REG_HOST=""
REG_REPO=""
REG_USER="${REGISTRY_USER:-}"
REG_PASS="${REGISTRY_PASS:-}"
if [ -n "${IMAGE_REF}" ]; then
    REG_HOST="${IMAGE_REF%%/*}"
    REG_REPO="${IMAGE_REF#*/}"
fi
case "${REG_USER}${REG_PASS}" in
*'"'* | *\\*)
    echo "ERROR: registry credentials contain unsupported quote or backslash characters" >&2
    exit 1
    ;;
esac
# Prevent registry credentials from leaking to provisioning/smoke subprocesses.
unset REGISTRY_PASS

export TART_NO_AUTO_PRUNE=1

WORK="$(cd "$(mktemp -d)" && pwd -P)"
mkdir -p "${OUT_DIR}"

VM_NAME="drydock-${IMAGE_NAME}-$$"
CREATED_VM=0
ATTACHED_DISK=""
CONTAINER_DEV=""
DATA_DEV=""
SYS_DEV=""
DATA_MOUNT=""
SYS_MOUNT=""
SWAPPED_HOMEBREW=0
SWAPPED_LOCAL=0
STAGED_ADMIN=0

say() { echo "==> [$(date -u +%H:%M:%S)] $*" >&2; }
die() {
    echo "ERROR: $*" >&2
    exit 1
}

restore_host_paths() {
    if [ "${SWAPPED_HOMEBREW}" = 1 ]; then
        sudo -n rm -rf /opt/homebrew || true
        sudo -n mv /opt/homebrew.runner /opt/homebrew || true
        SWAPPED_HOMEBREW=0
    fi
    if [ "${SWAPPED_LOCAL}" = 1 ]; then
        sudo -n find /usr/local -mindepth 1 -maxdepth 1 -exec rm -rf {} + || true
        if [ -d "${WORK}/usr-local.runner" ]; then
            sudo -n find "${WORK}/usr-local.runner" -mindepth 1 -maxdepth 1 -exec mv {} /usr/local/ \; || true
        fi
        SWAPPED_LOCAL=0
    fi
    if [ "${STAGED_ADMIN}" = 1 ]; then
        sudo -n rm -rf /Users/admin || true
        STAGED_ADMIN=0
    fi
}

detach_guest_disk() {
    if [ -n "${SYS_MOUNT}" ] && mount | grep -F " on ${SYS_MOUNT} " >/dev/null 2>&1; then
        sudo -n /usr/sbin/diskutil unmount force "${SYS_MOUNT}" >/dev/null 2>&1 || true
    fi
    if [ -n "${DATA_MOUNT}" ] && mount | grep -F " on ${DATA_MOUNT} " >/dev/null 2>&1; then
        sudo -n /usr/sbin/diskutil unmount "${DATA_MOUNT}" >/dev/null 2>&1 ||
            sudo -n /usr/sbin/diskutil unmount force "${DATA_MOUNT}" >/dev/null 2>&1 || true
    fi
    if [ -n "${CONTAINER_DEV}" ]; then
        sudo -n /usr/sbin/diskutil unmountDisk force "${CONTAINER_DEV}" >/dev/null 2>&1 || true
        CONTAINER_DEV=""
    fi
    if [ -n "${ATTACHED_DISK}" ]; then
        sudo -n /usr/bin/hdiutil detach "${ATTACHED_DISK}" >/dev/null 2>&1 ||
            sudo -n /usr/bin/hdiutil detach -force "${ATTACHED_DISK}" >/dev/null 2>&1 || true
        ATTACHED_DISK=""
    fi
}

cleanup() {
    local rc=$?
    set +e
    trap - EXIT INT TERM HUP
    restore_host_paths
    detach_guest_disk
    if [ "${CREATED_VM}" = 1 ] && command -v tart >/dev/null 2>&1; then
        tart delete "${VM_NAME}" >/dev/null 2>&1 || true
        CREATED_VM=0
    fi
    sudo -n rm -rf "${WORK}" || rm -rf "${WORK}" || true
    exit "${rc}"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

# ---- OCI registry helpers (Bearer auth via curl, credentials on stdin) ----

registry_manifest() {
    local host="$1" repo="$2" ref="$3" body="$4" hdr="${WORK}/headers"
    local accept="application/vnd.oci.image.manifest.v1+json,application/vnd.oci.image.index.v1+json,application/vnd.docker.distribution.manifest.v2+json"
    local url="https://${host}/v2/${repo}/manifests/${ref}"
    local status challenge realm service scope token

    status="$(/usr/bin/curl -sS --proto '=https' --tlsv1.2 -o "${body}" -D "${hdr}" -w '%{http_code}' -H "Accept: ${accept}" "${url}")"
    if [ "${status}" = 401 ]; then
        challenge="$(tr -d '\r' <"${hdr}" | awk 'tolower($1) == "www-authenticate:" && !n++ { sub(/^[^:]*: */, ""); print }')"
        case "${challenge}" in Bearer\ *) ;; *) die "${host}: unsupported auth challenge: ${challenge}" ;; esac
        realm="$(printf '%s\n' "${challenge}" | sed -n 's/.*realm="\([^"]*\)".*/\1/p')"
        service="$(printf '%s\n' "${challenge}" | sed -n 's/.*service="\([^"]*\)".*/\1/p')"
        scope="$(printf '%s\n' "${challenge}" | sed -n 's/.*scope="\([^"]*\)".*/\1/p')"
        [ -n "${scope}" ] || scope="repository:${repo}:pull"
        case "${realm}" in https://*) ;; *) die "${host}: non-HTTPS token realm: ${realm}" ;; esac
        token="$(
            if [ "${host}" = "${REG_HOST}" ] && [ -n "${REG_USER}" ]; then
                printf 'user = "%s:%s"\n' "${REG_USER}" "${REG_PASS}"
            fi | /usr/bin/curl -fsS --proto '=https' --tlsv1.2 -K - --get \
                --data-urlencode "service=${service}" --data-urlencode "scope=${scope}" "${realm}" |
                /usr/bin/python3 -c 'import json, sys; d = json.load(sys.stdin); print(d.get("token") or d.get("access_token") or "")'
        )"
        [ -n "${token}" ] || die "${host}: failed to acquire Bearer token from ${realm}"
        status="$(printf 'header = "Authorization: Bearer %s"\n' "${token}" |
            /usr/bin/curl -sS --proto '=https' --tlsv1.2 -K - -o "${body}" -D "${hdr}" -w '%{http_code}' -H "Accept: ${accept}" "${url}")"
    fi
    printf '%s\n' "${status}"
}

manifest_digest() {
    local body="$1" digest said
    digest="sha256:$(shasum -a 256 "${body}" | awk '{ print $1 }')"
    said="$(tr -d '\r' <"${WORK}/headers" | awk 'tolower($1) == "docker-content-digest:" && !n++ { print $2 }')"
    [ -z "${said}" ] || [ "${said}" = "${digest}" ] || die "digest mismatch: header=${said}, body=${digest}"
    printf '%s\n' "${digest}"
}

resolve_base_ref() {
    local ref="$1"
    case "${ref}" in
    *@sha256:*)
        printf '%s\n' "${ref}"
        return 0
        ;;
    esac
    local host="${ref%%/*}"
    local rest="${ref#*/}"
    local repo="${rest%:*}"
    local tag="${rest##*:}"
    local status
    status="$(registry_manifest "${host}" "${repo}" "${tag}" "${WORK}/base-manifest.json")"
    [ "${status}" = 200 ] || die "failed to resolve ${ref} (HTTP ${status})"
    /usr/bin/python3 -c 'import json, sys; m = json.load(open(sys.argv[1])); sys.exit(0 if "layers" in m else 1)' "${WORK}/base-manifest.json" ||
        die "${ref} did not resolve to a single-image OCI manifest (missing layers)"
    printf '%s/%s@%s\n' "${host}" "${repo}" "$(manifest_digest "${WORK}/base-manifest.json")"
}

# ---- Phase 0: Reclaim CI runner disk space ----

reclaim_disk() {
    say "Disk space before cleanup:"
    df -h /

    # Unregister and unmount Simulator runtime cryptex disk images before removing backing files.
    sudo -n xcrun simctl runtime delete all >/dev/null 2>&1 ||
        xcrun simctl runtime delete all >/dev/null 2>&1 || true

    mount | awk '/ on \/Library\/Developer\/CoreSimulator\/Volumes\// { print $1 }' | while read -r dev; do
        [ -n "${dev}" ] || continue
        sudo -n /usr/sbin/diskutil unmount force "${dev}" >/dev/null 2>&1 || true
        whole="$(printf '%s\n' "${dev}" | sed -E 's|^(/dev/disk[0-9]+).*|\1|')"
        [ -n "${whole}" ] && sudo -n /usr/bin/hdiutil detach -force "${whole}" >/dev/null 2>&1 || true
    done

    # Delete only the backing image/cache dirs—never recurse into CoreSimulator/Volumes mountpoints.
    sudo -n rm -rf /Library/Developer/CoreSimulator/Images \
                   /Library/Developer/CoreSimulator/Caches \
                   /Library/Developer/CoreSimulator/Cryptex \
                   /Library/Developer/CoreSimulator/Profiles \
                   "${RUNNER_HOME}/Library/Developer/CoreSimulator" \
                   "${RUNNER_HOME}/Library/Android" || true

    if [ -x /Library/Developer/CommandLineTools/usr/bin/python3 ]; then
        say "Command Line Tools present; removing all preinstalled /Applications/Xcode*.app"
        sudo -n rm -rf /Applications/Xcode*.app || true
        sudo -n xcode-select --switch /Library/Developer/CommandLineTools
    else
        active_dev="$(xcode-select -p 2>/dev/null || true)"
        active_xcode="${active_dev%/Contents/Developer}"
        say "Keeping active Xcode (${active_xcode}) for /usr/bin/python3; removing all other Xcode bundles"
        for app in /Applications/Xcode*.app; do
            [ -e "${app}" ] || continue
            if [ "${app}" != "${active_xcode}" ]; then
                sudo -n rm -rf "${app}" || true
            fi
        done
    fi

    /usr/bin/python3 --version
    say "Disk space after cleanup:"
    df -h /
}

# ---- Phase 1: Install Tart & prepare VM (runner /opt/homebrew untouched) ----

install_tart() {
    if ! command -v tart >/dev/null 2>&1; then
        say "Installing Tart from openai/tools/tart"
        HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1 brew tap openai/tools
        if HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1 brew trust --help >/dev/null 2>&1; then
            HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1 brew trust openai/tools
        fi
        HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1 brew install openai/tools/tart
    fi
    say "Tart version: $(tart --version)"
    say "Tart dynamic libraries (otool -L):"
    /usr/bin/otool -L "$(command -v tart)"
}

# ---- Phase 2: Offline attach, recovery removal, APFS resize & mount ----

attach_and_resize() {
    local disk_img="$1"
    say "Disk image format: $(file "${disk_img}")"

    # Prefer macOS 26 `diskutil image attach` (supports both raw and ASIF); fall back to hdiutil for raw.
    if /usr/sbin/diskutil image attach --noMount --plist "${disk_img}" >"${WORK}/attach.plist" 2>"${WORK}/attach.err"; then
        say "Attached image via diskutil image attach"
    else
        say "diskutil image attach returned non-zero ($(cat "${WORK}/attach.err")); falling back to hdiutil attach"
        /usr/bin/hdiutil attach -imagekey diskimage-class=CRawDiskImage -nomount -noverify -noautofsck -plist "${disk_img}" >"${WORK}/attach.plist"
    fi

    ATTACHED_DISK="$(/usr/bin/python3 - "${WORK}/attach.plist" <<'PY'
import plistlib, re, subprocess, sys

with open(sys.argv[1], "rb") as f:
    data = plistlib.load(f)

candidates = []
def walk(obj):
    if isinstance(obj, dict):
        for k, v in obj.items():
            if k in ("dev-entry", "DeviceNode", "DeviceIdentifier") and isinstance(v, str):
                candidates.append(v)
            elif k == "WholeDisks" and isinstance(v, list):
                candidates.extend(x for x in v if isinstance(x, str))
            else:
                walk(v)
    elif isinstance(obj, list):
        for item in obj:
            walk(item)

walk(data)
seen = {}
for c in candidates:
    m = re.match(r"^(?:/dev/)?(disk(\d+))$", c.strip())
    if m:
        seen["/dev/" + m.group(1)] = int(m.group(2))

if not seen:
    sys.stderr.write(f"Could not find whole disk in attach plist: {data!r}\n")
    sys.exit(1)

# Prefer the physical GUID partition disk (never a synthesized APFS container).
ordered = sorted(seen, key=lambda d: seen[d])
for dev in ordered:
    proc = subprocess.run(["/usr/sbin/diskutil", "list", "-plist", dev], capture_output=True)
    if proc.returncode == 0:
        info = plistlib.loads(proc.stdout)
        disks = info.get("AllDisksAndPartitions", [])
        if disks and disks[0].get("Content") == "GUID_partition_scheme":
            print(dev)
            sys.exit(0)

print(ordered[0])
PY
)"
    say "Attached physical disk: ${ATTACHED_DISK}"

    # Inspect partition table on the attached disk only.
    /usr/sbin/diskutil list -plist "${ATTACHED_DISK}" >"${WORK}/disk.plist"
    eval "$(/usr/bin/python3 - "${WORK}/disk.plist" <<'PY'
import plistlib, shlex, sys

with open(sys.argv[1], "rb") as f:
    data = plistlib.load(f)

disks = data.get("AllDisksAndPartitions", [])
if not disks:
    sys.exit("No disks in diskutil list plist")

parts = disks[0].get("Partitions", [])
apfs = [p["DeviceIdentifier"] for p in parts if p.get("Content") == "Apple_APFS"]
recovery = [p["DeviceIdentifier"] for p in parts if p.get("Content") == "Apple_APFS_Recovery"]
last_id = parts[-1]["DeviceIdentifier"] if parts else ""

if len(apfs) != 1:
    sys.exit(f"Expected 1 Apple_APFS partition, found {len(apfs)}: {apfs}")
if len(recovery) > 1:
    sys.exit(f"Expected at most 1 Apple_APFS_Recovery partition, found {len(recovery)}: {recovery}")

print(f"APFS_SLICE={shlex.quote(apfs[0])}")
print(f"RECOVERY_SLICE={shlex.quote(recovery[0] if recovery else '')}")
print(f"LAST_SLICE={shlex.quote(last_id)}")
PY
)"

    GUEST_RECOVERY_STATE="deleted"
    if [ -n "${RECOVERY_SLICE}" ]; then
        [ "${RECOVERY_SLICE}" = "${LAST_SLICE}" ] ||
            die "recovery partition ${RECOVERY_SLICE} is not the last partition (${LAST_SLICE}); refusing to alter"
        say "Removing trailing recovery partition ${RECOVERY_SLICE}"
        sudo -n /usr/sbin/diskutil eraseVolume free free "${RECOVERY_SLICE}"
    else
        say "No Apple_APFS_Recovery partition present"
    fi

    say "Repairing GPT backup header on ${ATTACHED_DISK} and resizing APFS container ${APFS_SLICE} to ${VM_DISK_GB} GB"
    (
        set +o pipefail
        yes | sudo -n /usr/sbin/diskutil repairDisk "${ATTACHED_DISK}"
    )
    sudo -n /usr/sbin/diskutil apfs resizeContainer "${APFS_SLICE}" 0

    # Resolve the exact synthesized APFS container backed by APFS_SLICE (never match by volume name globally).
    /usr/sbin/diskutil apfs list -plist >"${WORK}/apfs.plist"
    eval "$(/usr/bin/python3 - "${WORK}/apfs.plist" "${APFS_SLICE}" <<'PY'
import plistlib, shlex, sys

with open(sys.argv[1], "rb") as f:
    data = plistlib.load(f)
target_store = sys.argv[2]

container = None
for c in data.get("Containers", []):
    stores = [s.get("DeviceIdentifier") for s in c.get("PhysicalStores", [])]
    if target_store in stores:
        container = c
        break

if not container:
    sys.exit(f"No synthesized APFS container found for physical store {target_store}")

data_dev = ""
sys_dev = ""
for v in container.get("Volumes", []):
    roles = v.get("Roles") or []
    dev = v.get("DeviceIdentifier", "")
    if "Data" in roles:
        data_dev = "/dev/" + dev
    elif "System" in roles:
        sys_dev = "/dev/" + dev

if not data_dev or not sys_dev:
    sys.exit(f"Could not locate Data/System volumes in {container.get('ContainerReference')}: {container.get('Volumes')}")

print(f"CONTAINER_DEV={shlex.quote('/dev/' + container['ContainerReference'])}")
print(f"DATA_DEV={shlex.quote(data_dev)}")
print(f"SYS_DEV={shlex.quote(sys_dev)}")
PY
)"
    say "Synthesized container: ${CONTAINER_DEV} (Data=${DATA_DEV}, System=${SYS_DEV})"

    DATA_MOUNT="${WORK}/mnt-data"
    SYS_MOUNT="${WORK}/mnt-sys"
    mkdir -p "${DATA_MOUNT}" "${SYS_MOUNT}"

    sudo -n /usr/sbin/diskutil mount -mountPoint "${DATA_MOUNT}" "${DATA_DEV}"
    sudo -n /usr/sbin/diskutil enableOwnership "${DATA_DEV}"

    # Verify resized capacity reached at least 90% of VM_DISK_GB.
    have_kib="$(df -k "${DATA_MOUNT}" | awk 'NR == 2 { print $2 }')"
    want_kib="$((VM_DISK_GB * 9 / 10 * 1000000000 / 1024))"
    [ "${have_kib}" -ge "${want_kib}" ] ||
        die "resized APFS Data volume is $((have_kib * 1024 / 1000000000)) GB; expected at least $((VM_DISK_GB * 9 / 10)) GB"
    say "Resized Data volume mounted at ${DATA_MOUNT} ($((have_kib * 1024 / 1000000000)) GB)"

    # Mount System volume read-only briefly to read exact guest macOS version & build.
    if ! sudo -n /usr/sbin/diskutil mount readOnly -mountPoint "${SYS_MOUNT}" "${SYS_DEV}"; then
        say "Direct readOnly mount of ${SYS_DEV} failed; trying sealed snapshot ${SYS_DEV}s1"
        sudo -n /usr/sbin/diskutil mount readOnly -mountPoint "${SYS_MOUNT}" "${SYS_DEV}s1"
    fi
    sys_plist="${SYS_MOUNT}/System/Library/CoreServices/SystemVersion.plist"
    [ -r "${sys_plist}" ] || die "missing ${sys_plist}"
    GUEST_MACOS_VERSION="$(/usr/bin/plutil -extract ProductVersion raw -o - "${sys_plist}")"
    GUEST_MACOS_BUILD="$(/usr/bin/plutil -extract ProductBuildVersion raw -o - "${sys_plist}")"
    sudo -n /usr/sbin/diskutil unmount "${SYS_MOUNT}"
    say "Guest macOS: ${GUEST_MACOS_VERSION} (${GUEST_MACOS_BUILD})"
}

# ---- Atomic directory sync back into guest Data volume (via ditto) ----

sync_dir_to_guest() {
    local src="$1" dst="$2" owner="$3"
    local parent
    parent="$(dirname "${dst}")"
    # Remove any runtime UNIX domain sockets before ditto (ditto fails on type=s).
    sudo -n find "${src}" -type s -delete
    sudo -n mkdir -p "${parent}"
    sudo -n rm -rf "${dst}.new" "${dst}.old"
    sudo -n /usr/bin/ditto "${src}" "${dst}.new"
    sudo -n chown -R "${owner}" "${dst}.new"
    if [ -e "${dst}" ]; then
        sudo -n mv "${dst}" "${dst}.old"
    fi
    sudo -n mv "${dst}.new" "${dst}"
    sudo -n rm -rf "${dst}.old"
}

# ---- Main pipeline ----

if [ "${RECLAIM_DISK}" = "true" ]; then
    reclaim_disk
fi

BASE_REF="$(resolve_base_ref "${BASE_IMAGE}")"
say "Resolved base image: ${BASE_REF}"

install_tart

say "Pulling and cloning ${BASE_REF} -> ${VM_NAME}"
tart pull "${BASE_REF}"
tart clone "${BASE_REF}" "${VM_NAME}"
CREATED_VM=1
tart set "${VM_NAME}" --cpu "${VM_CPU}" --memory "${VM_MEMORY_MB}" --disk-size "${VM_DISK_GB}"
tart get "${VM_NAME}"

DISK_IMG="${TART_HOME}/vms/${VM_NAME}/disk.img"
[ -f "${DISK_IMG}" ] || die "missing VM disk image at ${DISK_IMG}"

attach_and_resize "${DISK_IMG}"

ADMIN_OWNER="$(stat -f '%u:%g' "${DATA_MOUNT}/Users/admin")"
HOMEBREW_OWNER="$(stat -f '%u:%g' "${DATA_MOUNT}/opt/homebrew")"
LOCAL_OWNER="$(stat -f '%u:%g' "${DATA_MOUNT}/usr/local" 2>/dev/null || echo "0:0")"
say "Guest ownership: Users/admin=${ADMIN_OWNER}, opt/homebrew=${HOMEBREW_OWNER}, usr/local=${LOCAL_OWNER}"

# ---- Optional probe-only mode ----
if [ "${PROBE_ONLY}" = "true" ]; then
    say "PROBE_ONLY=true: verifying ditto + numeric chown round-trip on ${DATA_MOUNT}"
    probe_src="${WORK}/probe-src"
    probe_dst="${DATA_MOUNT}/tmp/.drydock-ownership-probe"
    mkdir -p "${probe_src}"
    printf 'probe ok\n' >"${probe_src}/check.txt"
    sudo -n rm -rf "${probe_dst}"
    sudo -n /usr/bin/ditto "${probe_src}" "${probe_dst}"
    sudo -n chown -R "${ADMIN_OWNER}" "${probe_dst}"
    got_owner="$(stat -f '%u:%g' "${probe_dst}/check.txt")"
    sudo -n rm -rf "${probe_dst}"
    [ "${got_owner}" = "${ADMIN_OWNER}" ] || die "ownership round-trip mismatch: got ${got_owner}, want ${ADMIN_OWNER}"
    say "Ownership round-trip passed (${got_owner})"

    sudo -n /usr/sbin/diskutil unmount "${DATA_MOUNT}"
    sudo -n /usr/sbin/diskutil verifyVolume "${DATA_DEV}"
    detach_guest_disk
    say "Probe completed successfully!"
    exit 0
fi

# ---- Phase 3: Stage guest trees, provision, smoke-test, sync back ----

GUEST_CLT="${DATA_MOUNT}/Library/Developer/CommandLineTools"
[ -d "${GUEST_CLT}" ] || die "guest Command Line Tools missing at ${GUEST_CLT}"

# Snapshot runner home dotfiles so we can detect any getpwuid(501) leakage into /Users/runner.
runner_snapshot() {
    /usr/bin/python3 - "${RUNNER_HOME}" <<'PY'
import os, sys
home = sys.argv[1]
watch = [".cargo", ".rustup", ".gitconfig", ".zshenv", "fonttools"]
for name in watch:
    p = os.path.join(home, name)
    if os.path.lexists(p):
        st = os.lstat(p)
        print(f"{name}:{int(st.st_mtime)}:{st.st_size}")
    else:
        print(f"{name}:ABSENT")
PY
}
runner_snapshot >"${WORK}/runner-before.txt"

say "Staging guest /opt/homebrew, /Users/admin, and /usr/local onto host paths"
sudo -n mv /opt/homebrew /opt/homebrew.runner
SWAPPED_HOMEBREW=1

# /usr is SIP-protected, so move the top-level children inside /usr/local (O(1) rename on APFS)
# rather than renaming /usr/local itself or copying gigabytes of runner modules.
mkdir -p "${WORK}/usr-local.runner"
sudo -n mkdir -p /usr/local
sudo -n find /usr/local -mindepth 1 -maxdepth 1 -exec mv {} "${WORK}/usr-local.runner/" \;
SWAPPED_LOCAL=1

# Strip any stale UNIX domain sockets left by the base image build (e.g. ~/.ssh/agent/*),
# because ditto exits non-zero with "Operation not supported on socket".
sudo -n find "${DATA_MOUNT}/opt/homebrew" "${DATA_MOUNT}/Users/admin" -type s -delete
if [ -d "${DATA_MOUNT}/usr/local" ]; then
    sudo -n find "${DATA_MOUNT}/usr/local" -type s -delete
fi

sudo -n /usr/bin/ditto "${DATA_MOUNT}/opt/homebrew" /opt/homebrew
sudo -n /usr/bin/ditto "${DATA_MOUNT}/Users/admin" /Users/admin
STAGED_ADMIN=1
if [ -d "${DATA_MOUNT}/usr/local" ]; then
    sudo -n /usr/bin/ditto "${DATA_MOUNT}/usr/local" /usr/local
fi

HOST_USER="$(id -un)"
HOST_OWNER="$(id -u):$(id -g)"
sudo -n chown -R "${HOST_OWNER}" /opt/homebrew /Users/admin

say "Running ${IMAGE_NAME}/provision.sh (MACOSX_DEPLOYMENT_TARGET=${GUEST_MACOS_VERSION})"
# Keep USER/LOGNAME as the real macOS runner user so Ruby/Homebrew Dir.home(ENV["USER"])
# resolves in OpenDirectory, while HOME/RUSTUP_HOME/CARGO_HOME target /Users/admin.
HOME=/Users/admin \
USER="${HOST_USER}" \
LOGNAME="${HOST_USER}" \
RUSTUP_HOME=/Users/admin/.rustup \
CARGO_HOME=/Users/admin/.cargo \
DEVELOPER_DIR="${GUEST_CLT}" \
MACOSX_DEPLOYMENT_TARGET="${GUEST_MACOS_VERSION}" \
CARGO_BUILD_JOBS=2 \
CMAKE_BUILD_PARALLEL_LEVEL=2 \
GUEST_DATA_MOUNT="${DATA_MOUNT}" \
GUEST_MACOS_VERSION="${GUEST_MACOS_VERSION}" \
GUEST_MACOS_BUILD="${GUEST_MACOS_BUILD}" \
GUEST_RECOVERY_STATE="${GUEST_RECOVERY_STATE}" \
    /bin/bash "${IMAGE_DIR}/provision.sh" "${BASE_REF}" "${TAG}" "${REVISION}"

runner_snapshot >"${WORK}/runner-after.txt"
if ! diff -u "${WORK}/runner-before.txt" "${WORK}/runner-after.txt"; then
    die "provision.sh leaked files into ${RUNNER_HOME} (possible getpwuid mismatch)"
fi
say "Confirmed zero leakage into ${RUNNER_HOME}"

# Capture inventory artifacts and sync clean provisioned trees into the guest disk
# BEFORE running smoke.sh so smoke-test caches/artifacts never enter the image.
cp "/usr/local/share/${IMAGE_NAME}/versions.txt" "${OUT_DIR}/versions.txt"
cp "/usr/local/share/${IMAGE_NAME}/packages.txt" "${OUT_DIR}/packages.txt"

say "Syncing clean provisioned trees back to ${DATA_MOUNT} (via ditto + numeric chown)"
sync_dir_to_guest /opt/homebrew "${DATA_MOUNT}/opt/homebrew" "${HOMEBREW_OWNER}"
sync_dir_to_guest /Users/admin "${DATA_MOUNT}/Users/admin" "${ADMIN_OWNER}"
sync_dir_to_guest /usr/local "${DATA_MOUNT}/usr/local" "${LOCAL_OWNER}"

if [ -r "${IMAGE_DIR}/smoke.sh" ]; then
    say "Running ${IMAGE_NAME}/smoke.sh inside clean login zsh"
    smoke_cmd="bash $(printf '%q' "${IMAGE_DIR}/smoke.sh") $(printf '%q' "${IMAGE_DIR}/fips-probe") </dev/null"
    env -i \
        HOME=/Users/admin \
        USER="${HOST_USER}" \
        LOGNAME="${HOST_USER}" \
        SHELL=/bin/zsh \
        TERM=xterm-256color \
        DEVELOPER_DIR="${GUEST_CLT}" \
        CARGO_BUILD_JOBS=2 \
        CMAKE_BUILD_PARALLEL_LEVEL=2 \
        /bin/zsh -l <<EOF 2>&1 | tee "${OUT_DIR}/smoke.txt"
echo "job shell: \$0 (zsh \${ZSH_VERSION:-no}), CARGO_INSTALL_ROOT=\${CARGO_INSTALL_ROOT:-unset}"
${smoke_cmd}
exit \$?
EOF
fi

say "Restoring runner host paths"
restore_host_paths

say "Unmounting Data volume and verifying APFS integrity"
sudo -n /usr/sbin/diskutil unmount "${DATA_MOUNT}"
sudo -n /usr/sbin/diskutil verifyVolume "${DATA_DEV}"
detach_guest_disk

# ---- Phase 4: Record size & push OCI layers to GHCR (runner /opt/homebrew restored) ----

disk_bytes="$(($(du -k "${DISK_IMG}" | awk '{ print $1 }') * 1024))"
awk -v b="${disk_bytes}" 'BEGIN { printf "disk_written=%.2f GB\n", b / 1e9 }' | tee "${OUT_DIR}/size.txt"

if [ -z "${IMAGE_REF}" ] || [ "${PUSH}" != "true" ]; then
    say "Skipping push (IMAGE_REF='${IMAGE_REF}', PUSH='${PUSH}'); artifacts saved in ${OUT_DIR}"
    exit 0
fi

[ -n "${REG_USER}" ] && [ -n "${REG_PASS}" ] || die "push requires REGISTRY_USER and REGISTRY_PASS"

REMOTE_TAGS=("${IMAGE_REF}:${TAG}")
for extra in ${EXTRA_TAGS}; do
    REMOTE_TAGS+=("${IMAGE_REF}:${extra}")
done

say "Pushing ${VM_NAME} -> ${REMOTE_TAGS[*]}"
started="$(date +%s)"
TART_REGISTRY_HOSTNAME="${REG_HOST}" \
TART_REGISTRY_USERNAME="${REG_USER}" \
TART_REGISTRY_PASSWORD="${REG_PASS}" \
    tart push --concurrency 1 "${VM_NAME}" "${REMOTE_TAGS[@]}"
took="$(($(date +%s) - started))"

status="$(registry_manifest "${REG_HOST}" "${REG_REPO}" "${TAG}" "${WORK}/pushed.json")"
[ "${status}" = 200 ] || die "pushed manifest lookup failed for ${IMAGE_REF}:${TAG} (HTTP ${status})"
digest="$(manifest_digest "${WORK}/pushed.json")"
pushed_bytes="$(/usr/bin/python3 - "${WORK}/pushed.json" <<'PY'
import json, sys
with open(sys.argv[1]) as f:
    m = json.load(f)
total = m.get("config", {}).get("size", 0) + sum(l.get("size", 0) for l in m.get("layers", []))
print(total)
PY
)"

awk -v b="${pushed_bytes}" -v s="${took}" 'BEGIN { printf "pushed=%.2f GB\npush_seconds=%d\n", b / 1e9, s }' | tee -a "${OUT_DIR}/size.txt"
{
    echo "IMAGE_REF=${IMAGE_REF}@${digest}"
    echo "IMAGE_TAG=${TAG}"
    echo "IMAGE_DIGEST=${digest}"
    echo "BASE_REF=${BASE_REF}"
} | tee "${OUT_DIR}/image.env"

say "Done! Published ${IMAGE_REF}@${digest} (tag: ${TAG})"
