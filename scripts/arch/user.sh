#!/usr/bin/env sh
set -eu

USERNAME="${1:-tux}"

useradd --no-log-init --uid 1000 --user-group --groups wheel --create-home \
    --home-dir "/home/${USERNAME}" --shell /bin/bash "${USERNAME}"
passwd -l "${USERNAME}" >/dev/null
usermod --add-subuids 100000-165535 --add-subgids 100000-165535 "${USERNAME}"
sed -i 's!# %wheel ALL=(ALL:ALL) NOPASSWD: ALL!%wheel ALL=(ALL:ALL) NOPASSWD: ALL!g' /etc/sudoers
