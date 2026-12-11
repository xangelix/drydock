#!/usr/bin/env sh
set -eu

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
CONF_SRC="${1:-${SCRIPT_DIR}/pacman.conf}"

if [ ! -r "${CONF_SRC}" ]; then
    echo "Error: pacman.conf not found at ${CONF_SRC}" >&2
    exit 1
fi

pacman-key --init
pacman-key --populate archlinux
install -m 0644 "${CONF_SRC}" /etc/pacman.conf
