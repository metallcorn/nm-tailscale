#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
#
# Builds network-manager-tailscale_*.deb for the Debian/Ubuntu/KDE neon system
# it runs on. The Plasma settings page is compiled for the plasma-nm version
# installed here, so build on (or for) the same release the package is meant for.
#
#   packaging/deb/build.sh [OUTPUT_DIR]      default: build/deb
#
# Needs: git cmake g++ make pkg-config dpkg-dev extra-cmake-modules qt6-base-dev
#        libkf6coreaddons-dev libkf6i18n-dev libkf6widgetsaddons-dev
#        libkf6networkmanagerqt-dev libnm-dev plasma-nm gettext gpg
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="$(mkdir -p "${1:-$ROOT/build/deb}" && cd "${1:-$ROOT/build/deb}" && pwd)"
NAME=network-manager-tailscale
UI_SO=plasmanetworkmanagement_tailscaleui.so

"$ROOT/tools/build-plasma.sh"
PNM="$(cat "$ROOT/build/plasma-nm.version")"
# plasma-nm's full version with its epoch (KDE neon uses 4:), for Depends
PNM_DEP="$(dpkg-query -W -f='${Version}' plasma-nm | sed -E 's/-[^-]*$//')"
VERSION="$(cat "$ROOT/VERSION")+plasma$PNM"
ARCH="$(dpkg --print-architecture)"

WORK="$ROOT/build/deb-work"
PKG="$WORK/$NAME"
rm -rf "$WORK"
mkdir -p "$PKG/DEBIAN"

# ---- files
DESTDIR="$PKG" cmake --install "$ROOT/build/plasma" >/dev/null
so="$(find "$PKG" -name "$UI_SO")"
[ -n "$so" ] || { echo "the Plasma plugin was not installed" >&2; exit 1; }

PROG=/usr/libexec/nm-tailscale-service
install -D -m 0755 "$ROOT/src/nm-tailscale-service" "$PKG$PROG"
install -d "$PKG/usr/lib/NetworkManager/VPN" "$PKG/usr/lib/systemd/system"
sed "s|@PROGRAM@|$PROG|" "$ROOT/data/nm-tailscale-service.name.in" \
  > "$PKG/usr/lib/NetworkManager/VPN/nm-tailscale-service.name"
sed "s|@PROGRAM@|$PROG|" "$ROOT/data/nm-tailscale-sync.service.in" \
  > "$PKG/usr/lib/systemd/system/nm-tailscale-sync.service"
install -D -m 0644 "$ROOT/data/nm-tailscale-service.conf" \
  "$PKG/usr/share/dbus-1/system.d/nm-tailscale-service.conf"
install -D -m 0644 "$ROOT/build/plasma-nm.version" "$PKG/usr/lib/nm-tailscale/plasma-nm.version"
install -D -m 0644 "$ROOT/LICENSE" "$PKG/usr/share/doc/$NAME/copyright"
# the apt repository, so updates arrive with the system's (Discover, apt).
# Both are conffiles: they stay after removal (the repository keeps working)
# and go on purge.
install -D -m 0644 "$ROOT/packaging/apt/nm-tailscale.sources" \
  "$PKG/etc/apt/sources.list.d/nm-tailscale.sources"
install -d "$PKG/etc/apt/keyrings"
gpg --dearmor < "$ROOT/packaging/apt/nm-tailscale-archive-keyring.asc" \
  > "$PKG/etc/apt/keyrings/nm-tailscale-archive-keyring.gpg"
chmod 0644 "$PKG/etc/apt/keyrings/nm-tailscale-archive-keyring.gpg"
install -D -m 0644 "$ROOT/README.md" "$PKG/usr/share/doc/$NAME/README.md"
strip --strip-unneeded "$so"

# ---- shared library dependencies of the Plasma plugin
mkdir -p "$WORK/debian"
printf 'Source: %s\n\nPackage: %s\nArchitecture: any\n' "$NAME" "$NAME" > "$WORK/debian/control"
SHLIBS="$(cd "$WORK" && dpkg-shlibdeps -O --ignore-missing-info "$so" 2>/dev/null \
          | sed -n 's/^shlibs:Depends=//p')"
[ -n "$SHLIBS" ] || { echo "dpkg-shlibdeps found no dependencies" >&2; exit 1; }

# ---- control and maintainer scripts
cat > "$PKG/DEBIAN/control" <<EOF
Package: $NAME
Version: $VERSION
Architecture: $ARCH
Maintainer: metallcorn <7453436+metallcorn@users.noreply.github.com>
Installed-Size: $(du -sk --exclude=DEBIAN "$PKG" | cut -f1)
Depends: network-manager, python3, python3-gi, gir1.2-nm-1.0, plasma-nm (>= $PNM_DEP), $SHLIBS
Recommends: tailscale
Section: net
Priority: optional
Homepage: https://github.com/metallcorn/nm-tailscale
Description: Tailscale as a NetworkManager VPN connection
 Create, configure, sign in to and switch Tailscale from Plasma's network
 settings and applet, like any other VPN. Drives the tailscaled service
 (from the tailscale package) through its local API.
 .
 The Plasma settings page is built for plasma-nm $PNM. After a newer Plasma
 release it is switched off until a package built for that release is
 installed; connecting and disconnecting keep working meanwhile.
EOF

printf '%s\n' /etc/apt/sources.list.d/nm-tailscale.sources \
  /etc/apt/keyrings/nm-tailscale-archive-keyring.gpg > "$PKG/DEBIAN/conffiles"

cat > "$PKG/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = configure ]; then
  # left behind when a Plasma update switched off an older settings page
  find /usr/lib -path '*/plasma/network/vpn/plasmanetworkmanagement_tailscaleui.so.disabled' \
    -delete 2>/dev/null || true
  if [ -d /run/systemd/system ]; then
    systemctl daemon-reload || true
    systemctl reload dbus.service 2>/dev/null || true
  fi
  systemctl enable nm-tailscale-sync.service >/dev/null 2>&1 || true
  # NetworkManager keeps an idle plugin process around: make it start the new one
  pkill -f "nm-tailscale-service --bus-name" 2>/dev/null || true
fi
exit 0
EOF

cat > "$PKG/DEBIAN/prerm" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = remove ]; then
  systemctl disable nm-tailscale-sync.service >/dev/null 2>&1 || true
  find /usr/lib -path '*/plasma/network/vpn/plasmanetworkmanagement_tailscaleui.so.disabled' \
    -delete 2>/dev/null || true
fi
exit 0
EOF

cat > "$PKG/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = remove ] && [ -d /run/systemd/system ]; then
  systemctl daemon-reload || true
fi
exit 0
EOF
chmod 0755 "$PKG/DEBIAN/postinst" "$PKG/DEBIAN/prerm" "$PKG/DEBIAN/postrm"

DEB="$OUT/${NAME}_${VERSION}_${ARCH}.deb"
dpkg-deb --root-owner-group -Zxz --build "$PKG" "$DEB" >/dev/null
echo ":: $DEB"
