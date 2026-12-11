#!/usr/bin/env sh
set -eu

if [ -z "${1:-}" ]; then
    echo "Error: No architecture specified." >&2
    echo "Usage: $0 [v3|v4|znver4]" >&2
    exit 1
fi

ARCH_VERSION="$1"
case "${ARCH_VERSION}" in
    v3|v4|znver4) ;;
    *)
        echo "Error: Invalid argument '${ARCH_VERSION}'." >&2
        echo "Allowed values: v3, v4, znver4" >&2
        exit 1
        ;;
esac

# Trust CachyOS's signing key, pinned by full 40-character fingerprint.
FINGERPRINT=882DCFE48E2051D48E2562ABF3B607488DB35A47
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

cat > "${WORK}/cachyos.asc" <<'KEY'
-----BEGIN PGP PUBLIC KEY BLOCK-----

mQGNBGERxNwBDAD1aEVN8rdWBlV2sOwkiW1ddO44xKjdumwuGhoXP1pUzK4SkNUb
IrQ1cenckdxzZsS8cbXTvEteC4K8tTYxobZpgzAPhKZNECsyCyDf2DEYv7bS75gy
sdl0bh+mOXPjvOe9IK3eFPQWWFd0erYyf9SHjlZ0utOg3qZ2JuVupGOH8W3taKth
ijR98RzUqP5rPoMPKcrOdBUiIREHx0y6SwdyX0c2XKm52T3cP8O0MPsvZLbRwGU0
DTyr7knzuGhR9tLxsy4PqKz3tSUEGM7PhFcpEoRFvV/4Al8/OpRaPj3zRn6RbL1D
9ZAH9OblgHkQlK6MPnLOygoaAvjreMHK3ykjlRugUtnRBmQHhH+o3iXb8Ep5GXjZ
XJZazy5ZSTbuJ8+DcjuC/G459ePnQ658od2Sxz5OBRmK3a1taAtgszHio1EHb8Db
OZ+Za5E46VOHM/8sl8toGbK4JOqpgdQ3YqIH4R915WqCYnMvfTQbCiHLYzWHrgAA
awBu3kaV2MagPnkAEQEAAbQbQ2FjaHlPUyA8YWRtaW5AY2FjaHlvcy5vcmc+iQHO
BBMBCAA4AhsDBQsJCAcCBhUKCQgLAgQWAgMBAh4BAheAFiEEiC3P5I4gUdSOJWKr
87YHSI2zWkcFAmTUdqcACgkQ87YHSI2zWkc2ygwAknD+O2LQeHp1tEYwplF9Rthq
uPN64IxC/8nAc+L92fSOkVJKUfRh0PJcCCZgpTBAa7UV++GsT9SZ8jRtUPDfAy/R
0TSwKkEC6b1291xNdV3O83CtkSJRTP39nVCefXrBUpIwmkQJuytBF1qypTuw4jom
orcbmE40O7uNDe0FpZOJkUxT1sVJqj+y2h4mJsDuEAYKVQa4809yDwlQOYlLg6i3
wEBut7PPh8bEFWycNElKseh3dpQfvFVWMcUBafpQq7Q9zVFDW3nCUkFBMErcLb0y
VARQizrO3GqmWSU0zmgs8ruc3HnYjIfLIU68JRDsLdFgzIstEasnOskdUYywdvYw
BeGpCQX2ZFcTosLrZc1SRAk/XKioVXeHA92dcQacBClzKCmbat0CcNng5phu9fom
xGbNijvV5NWmQITw7j2sco0nLtfx2MiyRlR8s6pgrZ/VgfGq5K2gM306MgshgyMW
oIELm7aUTkbY+QH4v0y+U/KUNeHetDZhsMLwZq1D
=CxeQ
-----END PGP PUBLIC KEY BLOCK-----
KEY

pacman-key --add "${WORK}/cachyos.asc"
pacman-key --lsign-key "${FINGERPRINT}"

# Bootstrap keyring, mirrorlists, and pacman from [cachyos] with full signature verification.
cat > "${WORK}/pacman.conf" <<'CONF'
[options]
Architecture = auto
SigLevel = Required DatabaseRequired
DisableSandbox

[cachyos]
Server = https://mirror.cachyos.org/repo/$arch/$repo
CONF

pacman --config "${WORK}/pacman.conf" -Sy --noconfirm \
    cachyos/cachyos-keyring \
    cachyos/cachyos-mirrorlist \
    cachyos/cachyos-v3-mirrorlist \
    cachyos/cachyos-v4-mirrorlist \
    cachyos/pacman

rm -f /etc/pacman.conf.pacnew

case "${ARCH_VERSION}" in
    v3)
        echo "Enabling CachyOS v3 repositories..."
        sed -i -E '/cachyos.*v3|\[cachyos\]|cachyos-mirrorlist/s/^# ?//' /etc/pacman.conf
        ;;
    v4)
        echo "Enabling CachyOS v4 repositories..."
        sed -i -E '/cachyos.*-v4\]|cachyos-v4-mirrorlist|\[cachyos\]|cachyos-mirrorlist/s/^# ?//' /etc/pacman.conf
        ;;
    znver4)
        echo "Enabling CachyOS znver4 repositories..."
        sed -i -E '/cachyos.*znver4|cachyos-v4-mirrorlist|\[cachyos\]|cachyos-mirrorlist/s/^# ?//' /etc/pacman.conf
        ;;
esac
