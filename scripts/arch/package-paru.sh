#!/usr/bin/env sh
set -eu

pacman -Syu --noconfirm paru

sed -i '/BottomUp/s/^#\s*//' /etc/paru.conf
sed -i '/SudoLoop/s/^#\s*//' /etc/paru.conf
