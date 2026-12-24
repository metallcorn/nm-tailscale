#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
#
# Installs Tailscale support for NetworkManager and KDE Plasma.
#
#   ./install.sh                 build what is needed and install (asks for sudo)
#   ./install.sh --uninstall     remove everything again
#
# Options:
#   --no-plasma          only the NetworkManager part (no settings page in Plasma)
#   --no-sync            do not enable the boot-time state sync service
#   --create-connection  also create a ready-made "Tailscale" connection
#   --yes                install missing packages without asking
#
# Run it as your normal user: the Plasma part is compiled first (natively, or
# in a distrobox container on SteamOS), then sudo is used to install.
#
# Regular distributions get the files in /usr. Image-based ones with a
# read-only /usr (SteamOS, Fedora Atomic) get them in /etc and /var, which
# survive system updates.
set -euo pipefail

SERVICE=org.freedesktop.NetworkManager.tailscale
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BOX=nm-tailscale-build

PLASMA=1
SYNC=1
CREATE_CONNECTION=0
ASSUME_YES=0
ACTION=user_install
PRIV_ARGS=()

while [ $# -gt 0 ]; do
  case "$1" in
    --no-plasma) PLASMA=0 ;;
    --no-sync) SYNC=0 ;;
    --create-connection) CREATE_CONNECTION=1 ;;
    -y|--yes) ASSUME_YES=1 ;;
    --uninstall) ACTION=user_uninstall ;;
    # internal: the part that runs as root
    --privileged-install) ACTION=do_install ;;
    --privileged-uninstall) ACTION=do_uninstall ;;
    --with-plasma=*) PLASMA_BUILD="${1#*=}" ;;
    -h|--help) sed -n '3,21p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

say()  { printf '\033[1;34m::\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m!!\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mxx\033[0m %s\n' "$*" >&2; exit 1; }

ask() { # question -> 0 = yes
  [ "$ASSUME_YES" = 1 ] && return 0
  local a; read -r -p "$1 [Y/n] " a
  case "$a" in n|N|no|No) return 1 ;; *) return 0 ;; esac
}

pkg_manager() {
  if   command -v apt-get >/dev/null; then echo apt
  elif command -v dnf     >/dev/null; then echo dnf
  elif command -v zypper  >/dev/null; then echo zypper
  elif command -v pacman  >/dev/null; then echo pacman
  fi
}

pkg_install() { # packages...
  case "$(pkg_manager)" in
    apt)    sudo apt-get install -y "$@" ;;
    dnf)    sudo dnf install -y "$@" ;;
    zypper) sudo zypper --non-interactive install "$@" ;;
    pacman) sudo pacman -S --needed --noconfirm "$@" ;;
    *) die "install these packages by hand: $*" ;;
  esac
}

is_steamos() { grep -qx 'ID=steamos' /etc/os-release 2>/dev/null; }

plasma_nm_version() {
  if command -v pacman >/dev/null && pacman -Q plasma-nm >/dev/null 2>&1; then
    pacman -Q plasma-nm | awk '{print $2}' | sed 's/-[0-9]*$//'
  elif command -v dpkg-query >/dev/null && dpkg-query -W -f='${Version}' plasma-nm >/dev/null 2>&1; then
    dpkg-query -W -f='${Version}' plasma-nm | sed -E 's/^[0-9]+://; s/[-+~].*$//'
  elif command -v rpm >/dev/null && rpm -q plasma-nm >/dev/null 2>&1; then
    rpm -q --qf '%{VERSION}' plasma-nm
  else
    return 1
  fi
}

# ==========================================================================
# user part: build the Plasma plugin, then hand over to root
# ==========================================================================

native_build_deps() {
  case "$(pkg_manager)" in
    apt) echo cmake g++ git pkg-config gettext extra-cmake-modules qt6-base-dev \
              libkf6networkmanagerqt-dev libkf6i18n-dev libkf6coreaddons-dev \
              libkf6widgetsaddons-dev libnm-dev ;;
    dnf) echo cmake gcc-c++ git pkgconf gettext extra-cmake-modules qt6-qtbase-devel \
              kf6-networkmanager-qt-devel kf6-ki18n-devel kf6-kcoreaddons-devel \
              kf6-kwidgetsaddons-devel NetworkManager-libnm-devel ;;
    zypper) echo cmake gcc-c++ git pkg-config gettext-tools kf6-extra-cmake-modules \
              qt6-base-devel kf6-networkmanager-qt-devel kf6-ki18n-devel \
              kf6-kcoreaddons-devel kf6-kwidgetsaddons-devel NetworkManager-devel ;;
    pacman) echo base-devel cmake git gettext extra-cmake-modules qt6-base \
              networkmanager-qt ki18n kcoreaddons kwidgetsaddons libnm ;;
  esac
}

build_plasma_plugin() {
  local ver so="$HERE/build/plasma/bin/plasmanetworkmanagement_tailscaleui.so"
  ver="$(plasma_nm_version)"
  if [ -f "$so" ] && [ "$(cat "$HERE/build/plasma-nm.version" 2>/dev/null)" = "$ver" ] \
     && [ -z "$(find "$HERE/plasma" -type f -newer "$so" -print -quit)" ]; then
    say "Plasma plugin already built for plasma-nm $ver"
    return
  fi
  say "building the Plasma plugin for plasma-nm $ver"
  if is_steamos; then
    command -v distrobox >/dev/null || die "distrobox is needed to build on SteamOS"
    say "SteamOS has no compiler: building in the distrobox container '$BOX'"
    "$HERE/tools/steamos-build-env.sh" "$BOX"
    "$HERE/tools/build-plasma.sh" --box "$BOX"
  else
    if ! command -v cmake >/dev/null || ! command -v c++ >/dev/null \
       || ! { [ -d /usr/share/ECM ] || [ -d /usr/share/cmake/ECM ]; }; then
      local deps; deps="$(native_build_deps)"
      [ -n "$deps" ] || die "install a C++ compiler, CMake and the KF6/Qt6 development packages"
      ask "Install build dependencies ($deps)?" || die "cannot build without them"
      # shellcheck disable=SC2086
      pkg_install $deps
    fi
    "$HERE/tools/build-plasma.sh"
  fi
}

user_install() {
  [ "$(id -u)" -ne 0 ] || die "run ./install.sh as your normal user, it uses sudo itself"
  local args=(--privileged-install)
  [ "$SYNC" = 0 ] && args+=(--no-sync)
  [ "$CREATE_CONNECTION" = 1 ] && args+=(--create-connection)
  [ "$ASSUME_YES" = 1 ] && args+=(--yes)

  if [ "$PLASMA" = 1 ] && plasma_nm_version >/dev/null; then
    build_plasma_plugin
    args+=(--with-plasma="$HERE/build")
  elif [ "$PLASMA" = 1 ]; then
    say "plasma-nm is not installed: skipping the Plasma settings page"
    [ "$CREATE_CONNECTION" = 1 ] || args+=(--create-connection)
  else
    [ "$CREATE_CONNECTION" = 1 ] || args+=(--create-connection)
  fi
  say "installing (sudo)"
  sudo -- "$HERE/install.sh" "${args[@]}"
}

user_uninstall() {
  if [ "$(id -u)" -eq 0 ]; then do_uninstall; else sudo -- "$HERE/install.sh" --privileged-uninstall; fi
}

# ==========================================================================
# root part
# ==========================================================================

writable() { # dir
  local d="$1" f
  mkdir -p "$d" 2>/dev/null || return 1
  f="$d/.nm-tailscale-$$"
  touch "$f" 2>/dev/null || return 1
  rm -f "$f"
}

STATE_DIR=/var/lib/nm-tailscale
# Sourced by startplasma only, so Steam and other programs are not affected.
PLASMA_ENV=/etc/xdg/plasma-workspace/env/nm-tailscale.sh
# SteamOS drops changes in /etc on updates unless they are listed here.
KEEP_FILE=/etc/atomic-update.conf.d/nm-tailscale.conf
UI_SO=plasmanetworkmanagement_tailscaleui.so
UI_MO=plasmanetworkmanagement_tailscaleui.mo

# Every place an install may have put files, for clean uninstall.
ALL_FILES=(
  /usr/lib/nm-tailscale/nm-tailscale-service
  /usr/local/libexec/nm-tailscale-service
  $STATE_DIR/nm-tailscale-service
  /usr/lib/NetworkManager/VPN/nm-tailscale-service.name
  /etc/NetworkManager/VPN/nm-tailscale-service.name
  /usr/share/dbus-1/system.d/nm-tailscale-service.conf
  /etc/dbus-1/system.d/nm-tailscale-service.conf
  /etc/systemd/system/nm-tailscale-sync.service
  /etc/environment.d/60-nm-tailscale.conf  # used by early versions
  $PLASMA_ENV
  $KEEP_FILE
  $STATE_DIR/plasma-nm.version
)

ui_files() { # every Plasma plugin / translation we may have installed
  find /usr/lib /usr/lib64 /usr/local/lib $STATE_DIR -path "*plasma/network/vpn/$UI_SO*" 2>/dev/null || true
  find /usr/share/locale /usr/local/share/locale $STATE_DIR -name "$UI_MO" 2>/dev/null || true
}

reload_dbus() {
  busctl call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus \
    ReloadConfig >/dev/null 2>&1 || systemctl reload dbus.service 2>/dev/null || true
}

our_connections() {
  nmcli -t -f UUID,TYPE connection show 2>/dev/null | while IFS=: read -r uuid type; do
    [ "$type" = vpn ] || continue
    [ "$(nmcli -g vpn.service-type connection show uuid "$uuid" 2>/dev/null)" = "$SERVICE" ] \
      && echo "$uuid"
  done
}

have_gi_nm() {
  /usr/bin/python3 -I -c 'import gi; gi.require_version("NM", "1.0"); from gi.repository import NM' 2>/dev/null
}

install_runtime_deps() {
  local pkgs=()
  case "$(pkg_manager)" in
    apt)    pkgs=(python3-gi gir1.2-nm-1.0) ;;
    dnf)    pkgs=(python3-gobject NetworkManager-libnm) ;;
    zypper) pkgs=(python3-gobject typelib-1_0-NM-1_0) ;;
    pacman) pkgs=(python-gobject libnm) ;;
    *) die "PyGObject and the NM 1.0 typelib are missing; install them with your package manager" ;;
  esac
  ask "Install ${pkgs[*]}?" || die "dependencies missing"
  case "$(pkg_manager)" in
    apt)    apt-get install -y "${pkgs[@]}" ;;
    dnf)    dnf install -y "${pkgs[@]}" ;;
    zypper) zypper --non-interactive install "${pkgs[@]}" ;;
    pacman) pacman -S --needed --noconfirm "${pkgs[@]}" ;;
  esac
}

do_uninstall() {
  if command -v nmcli >/dev/null; then
    for uuid in $(our_connections); do
      say "removing NetworkManager connection $uuid"
      nmcli connection down uuid "$uuid" >/dev/null 2>&1 || true
      nmcli connection delete uuid "$uuid" >/dev/null
    done
  fi
  if [ -e /etc/systemd/system/nm-tailscale-sync.service ]; then
    systemctl disable nm-tailscale-sync.service >/dev/null 2>&1 || true
  fi
  local f
  for f in "${ALL_FILES[@]}" $(ui_files); do
    if [ -e "$f" ]; then say "removing $f"; rm -f "$f"; fi
  done
  rm -rf "$STATE_DIR"
  rmdir /usr/lib/nm-tailscale 2>/dev/null || true
  systemctl daemon-reload 2>/dev/null || true
  reload_dbus
  say "done. Tailscale itself was left as it is."
}

do_install() {
  [ "$(id -u)" -eq 0 ] || die "internal: --privileged-install must run as root"
  command -v nmcli >/dev/null || die "NetworkManager (nmcli) not found"
  [ -x /usr/bin/python3 ] || die "/usr/bin/python3 not found"
  command -v ip >/dev/null || die "'ip' (iproute2) not found"
  have_gi_nm || { install_runtime_deps; have_gi_nm || die "python3 still cannot load the NM typelib"; }

  if ! command -v tailscale >/dev/null && [ ! -S /run/tailscale/tailscaled.sock ]; then
    warn "Tailscale does not seem to be installed. Everything will be installed,"
    warn "but the connection only works once tailscaled runs."
    warn "  https://tailscale.com/download/linux"
  fi

  # ---- layout
  local prog name_dir dbus_dir layout immutable=0
  if writable /usr/lib/NetworkManager/VPN; then
    layout="system (/usr)"
    prog=/usr/lib/nm-tailscale/nm-tailscale-service
    name_dir=/usr/lib/NetworkManager/VPN
    dbus_dir=/usr/share/dbus-1/system.d
  else
    immutable=1
    layout="read-only /usr: /etc and /var"
    if writable /usr/local/libexec; then
      prog=/usr/local/libexec/nm-tailscale-service
    else
      prog=$STATE_DIR/nm-tailscale-service
    fi
    name_dir=/etc/NetworkManager/VPN
    dbus_dir=/etc/dbus-1/system.d
  fi
  say "layout: $layout"

  # leftovers of an install with another layout
  local f
  for f in "${ALL_FILES[@]}"; do
    case "$f" in "$prog"|"$name_dir"/*|"$dbus_dir"/*|/etc/systemd/*|$STATE_DIR/*) ;; *) rm -f "$f" ;; esac
  done

  # ---- NetworkManager service plugin
  install -D -m 0755 "$HERE/src/nm-tailscale-service" "$prog"
  install -d -m 0755 "$name_dir" "$dbus_dir"
  sed "s|@PROGRAM@|$prog|" "$HERE/data/nm-tailscale-service.name.in" \
    > "$name_dir/nm-tailscale-service.name"
  install -m 0644 "$HERE/data/nm-tailscale-service.conf" "$dbus_dir/nm-tailscale-service.conf"
  # NetworkManager keeps an idle plugin process around: make it start the new one
  pkill -f "nm-tailscale-service --bus-name" 2>/dev/null || pkill -f "$prog\$" 2>/dev/null || true
  say "installed $prog"
  say "installed $name_dir/nm-tailscale-service.name"
  say "installed $dbus_dir/nm-tailscale-service.conf"
  reload_dbus

  if [ -d /etc/atomic-update.conf.d ]; then
    printf '%s\n' "$name_dir/nm-tailscale-service.name" \
      "$dbus_dir/nm-tailscale-service.conf" "$PLASMA_ENV" > "$KEEP_FILE"
    say "installed $KEEP_FILE (keeps the files across SteamOS updates)"
  fi

  # ---- Plasma settings page
  local new_session=0
  if [ -n "${PLASMA_BUILD:-}" ]; then
    local so="$PLASMA_BUILD/plasma/bin/$UI_SO" plugdir localedir existing
    [ -f "$so" ] || die "Plasma plugin was not built ($so missing)"
    for f in $(ui_files); do rm -f "$f"; done
    if [ "$immutable" = 1 ]; then
      plugdir=$STATE_DIR/qt6/plugins/plasma/network/vpn
      localedir=$STATE_DIR/share/locale
      install -d -m 0755 "$(dirname "$PLASMA_ENV")"
      cat > "$PLASMA_ENV" <<EOF
# nm-tailscale: Plasma settings page for Tailscale lives outside the read-only /usr
case ":\$QT_PLUGIN_PATH:" in *:$STATE_DIR/qt6/plugins:*) ;; *)
  export QT_PLUGIN_PATH="\${QT_PLUGIN_PATH:+\$QT_PLUGIN_PATH:}$STATE_DIR/qt6/plugins" ;;
esac
case ":\$XDG_DATA_DIRS:" in *:$STATE_DIR/share:*) ;; *)
  export XDG_DATA_DIRS="\${XDG_DATA_DIRS:-/usr/local/share:/usr/share}:$STATE_DIR/share" ;;
esac
EOF
      say "installed $PLASMA_ENV"
      new_session=1
    else
      # next to plasma-nm's own VPN plugins, wherever this distribution keeps them
      existing="$(find /usr/lib /usr/lib64 -path '*/plasma/network/vpn/plasmanetworkmanagement_*.so' \
                  ! -name "$UI_SO" -print -quit 2>/dev/null)"
      if [ -n "$existing" ]; then
        plugdir="$(dirname "$existing")"
      else
        plugdir="$(dirname "$(find /usr/lib /usr/lib64 -name 'libplasmanm_editor.so*' -print -quit)")/qt6/plugins/plasma/network/vpn"
      fi
      localedir=/usr/share/locale
    fi
    install -D -m 0644 "$so" "$plugdir/$UI_SO"
    say "installed $plugdir/$UI_SO"
    local mo
    for mo in "$PLASMA_BUILD"/plasma/locale/*/LC_MESSAGES/$UI_MO; do
      [ -e "$mo" ] || continue
      local lang; lang="$(basename "$(dirname "$(dirname "$mo")")")"
      install -D -m 0644 "$mo" "$localedir/$lang/LC_MESSAGES/$UI_MO"
    done
    install -D -m 0644 "$PLASMA_BUILD/plasma-nm.version" "$STATE_DIR/plasma-nm.version"
  fi

  # ---- boot-time sync (also guards the Plasma plugin after Plasma updates)
  if [ "$SYNC" = 1 ]; then
    sed "s|@PROGRAM@|$prog|" "$HERE/data/nm-tailscale-sync.service.in" \
      > /etc/systemd/system/nm-tailscale-sync.service
    systemctl daemon-reload
    systemctl enable nm-tailscale-sync.service >/dev/null 2>&1
    say "enabled nm-tailscale-sync.service"
  fi

  # ---- optional ready-made connection
  if [ "$CREATE_CONNECTION" = 1 ]; then
    if [ -n "$(our_connections)" ]; then
      say "a Tailscale connection already exists, kept it"
    else
      local ok=0
      for _ in 1 2 3 4 5; do
        if nmcli connection add type vpn con-name Tailscale vpn-type "$SERVICE" \
             connection.autoconnect no >/dev/null 2>&1; then ok=1; break; fi
        sleep 1
      done
      if [ "$ok" = 1 ]; then say "created connection 'Tailscale'"
      else warn "could not create the connection; restart NetworkManager and add it again"; fi
    fi
  fi

  echo
  if [ -n "${PLASMA_BUILD:-}" ]; then
    say "Done. Add the connection in System Settings > Wi-Fi & Networking > + > Tailscale."
    [ "$new_session" = 1 ] && say "Log out and back in (or reboot) first, so Plasma sees the new plugin."
  else
    say "Done. Switch it with: nmcli connection up Tailscale / nmcli connection down Tailscale"
  fi
  say "Logs: journalctl -t nm-tailscale"
}

"$ACTION"
