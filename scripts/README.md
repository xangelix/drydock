# Portable OS Bootstrap Scripts

Standalone setup scripts used by `drydock` images and usable from external
containers or hosts.

## Using inside `drydock`

`drydock` Containerfiles never fetch scripts over the network from a mutable
branch. Instead, they bind-mount `scripts/arch` from the exact commit being
built:

```sh
podman build --build-context init=scripts/arch images/arch-base
```

## Using from external containers or hosts

Always pin by **immutable commit SHA** and verify against [`SHA256SUMS`](SHA256SUMS)
(validated on every CI run):

```sh
COMMIT="<40-char-git-sha>"
SHA256="<sha256-from-scripts/SHA256SUMS>"

curl -fsSL "https://raw.githubusercontent.com/xangelix/drydock/${COMMIT}/scripts/arch/repo-cachyos.sh" -o /tmp/repo-cachyos.sh
printf '%s  /tmp/repo-cachyos.sh\n' "${SHA256}" | sha256sum -c -
sh /tmp/repo-cachyos.sh znver4
rm -f /tmp/repo-cachyos.sh
```

After modifying any file under `scripts/arch/`, regenerate `SHA256SUMS`:

```sh
(cd scripts && sha256sum arch/* | LC_ALL=C sort -k2 > SHA256SUMS)
```
