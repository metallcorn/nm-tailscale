#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
#
# Creates a distrobox container for building the Plasma UI plugin on SteamOS.
# SteamOS ships no compiler or headers, and a Plasma plugin must be built
# against exactly the Qt / KF6 / plasma-nm versions the system runs. The
# container therefore uses SteamOS's own package repositories and keys, and
# its packages are synced (also downgraded) to the host's versions.
set -euo pipefail
BOX="${1:-nm-tailscale-build}"

if ! distrobox list | awk -F'|' '{gsub(/ /,"",$2); print $2}' | grep -qx "$BOX"; then
  distrobox create --yes --name "$BOX" --image docker.io/library/archlinux:latest \
    --no-entry
fi

distrobox enter "$BOX" -- sudo bash -euo pipefail -c '
  H=/run/host
  {
    printf "[options]\nHoldPkg = pacman glibc\nArchitecture = auto\nParallelDownloads = 5\n"
    printf "DownloadUser = alpm\nDisableSandboxFilesystem\n"
    printf "SigLevel = Required DatabaseOptional\nLocalFileSigLevel = Optional\n"
    # the SteamOS filesystem package does not fit a container; nothing links to it
    printf "IgnorePkg = filesystem\n\n"
    sed -n "/^\[jupiter/,\$p" $H/etc/pacman.conf
  } > /etc/pacman.conf
  cp $H/etc/pacman.d/mirrorlist /etc/pacman.d/mirrorlist
  cp $H/usr/share/pacman/keyrings/holo* /usr/share/pacman/keyrings/
  if ! pacman-key --list-secret-keys >/dev/null 2>&1 || [ -z "$(pacman-key --list-secret-keys 2>/dev/null)" ]; then
    rm -rf /etc/pacman.d/gnupg; pacman-key --init >/dev/null 2>&1
  fi
  pacman-key --populate archlinux holo >/dev/null
  pacman -Syuu --noconfirm
  pacman -S --needed --noconfirm base-devel cmake extra-cmake-modules git \
    qt6-base qt6-declarative plasma-nm networkmanager-qt libnm \
    ki18n kcoreaddons kwidgetsaddons kcompletion kio kwallet kconfigwidgets
'
echo "build container '$BOX' is ready"
