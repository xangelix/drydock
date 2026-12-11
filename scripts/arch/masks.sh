#!/usr/bin/env sh
set -eu

# Mask systemd units that are not applicable inside containers.
systemctl mask \
    systemd-remount-fs.service \
    dev-hugepages.mount \
    sys-fs-fuse-connections.mount \
    getty.target \
    console-getty.service \
    systemd-udev-trigger.service \
    systemd-udevd.service \
    systemd-random-seed.service \
    systemd-machine-id-commit.service \
    systemd-firstboot.service
