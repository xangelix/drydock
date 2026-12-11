#!/usr/bin/env sh
set -eu

sed -i "s/^#MAKEFLAGS=\"-j2\"$/MAKEFLAGS=\"-j$(nproc)\"/" /etc/makepkg.conf
