#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
#
# Builds the Plasma UI plugin against the plasma-nm version installed on this
# system. Output: build/plasma/bin/plasmanetworkmanagement_tailscaleui.so
#
#   tools/build-plasma.sh            build natively (needs compiler + -dev packages)
#   tools/build-plasma.sh --box NAME build inside a distrobox (SteamOS)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BOX=""
[ "${1:-}" = "--box" ] && BOX="$2"

plasma_nm_version() {
  if command -v pacman >/dev/null && pacman -Q plasma-nm >/dev/null 2>&1; then
    pacman -Q plasma-nm | awk '{print $2}' | sed 's/-[0-9]*$//'
  elif command -v dpkg-query >/dev/null && dpkg-query -W -f='${Version}' plasma-nm >/dev/null 2>&1; then
    dpkg-query -W -f='${Version}' plasma-nm | sed -E 's/^[0-9]+://; s/[-+~].*$//'
  elif command -v rpm >/dev/null && rpm -q plasma-nm >/dev/null 2>&1; then
    rpm -q --qf '%{VERSION}' plasma-nm
  else
    echo "cannot find the installed plasma-nm version" >&2; return 1
  fi
}

VER="$(plasma_nm_version)"
SRC="$ROOT/build/plasma-nm-$VER"
if [ ! -f "$SRC/libs/editor/vpnuiplugin.h" ]; then
  echo ":: fetching plasma-nm $VER headers"
  ok=0
  # invent.kde.org refuses some networks (CI runners): fall back to KDE's GitHub mirror
  for url in https://invent.kde.org/plasma/plasma-nm.git https://github.com/KDE/plasma-nm.git; do
    rm -rf "$SRC"
    if git -c advice.detachedHead=false clone -q --depth 1 --branch "v$VER" "$url" "$SRC"; then
      ok=1; break
    fi
  done
  [ "$ok" = 1 ] || { echo "cannot fetch plasma-nm $VER sources" >&2; exit 1; }
fi
echo "$VER" > "$ROOT/build/plasma-nm.version"

CMD="cmake -S '$ROOT/plasma' -B '$ROOT/build/plasma' -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX=/usr -DPLASMA_NM_SOURCE_DIR='$SRC' -DBUILD_TESTING=OFF >/dev/null \
  && cmake --build '$ROOT/build/plasma' -j\$(nproc)"
if [ -n "$BOX" ]; then
  distrobox enter "$BOX" -- bash -c "$CMD"
else
  bash -c "$CMD"
fi
echo ":: built for plasma-nm $VER: $ROOT/build/plasma/bin/plasmanetworkmanagement_tailscaleui.so"
