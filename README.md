# NetworkManager-tailscale

Tailscale as a first-class connection in NetworkManager and KDE Plasma.
Create it, configure it, sign in and switch it on and off from
**System Settings → Wi-Fi & Networking** and the network applet, like any other
VPN. No tray app and no terminal needed.

* **Settings page in Plasma:** exit node (picked from your tailnet), local network
  access while using it, MagicDNS, subnet routes, offering this device as an exit
  node, Tailscale SSH, blocking incoming connections, device name, and a
  self-hosted coordination server (Headscale).
* **Sign-in from the desktop:** if the device is not signed in, Plasma shows a
  dialog with the sign-in link. It closes on its own once you have signed in.
* **Applet stays in sync:** `tailscale down` from a terminal, or tailscaled
  stopping, switches the connection off in the applet. At boot it is shown as on
  if Tailscale is running.
* Works without Plasma too (GNOME, `nmcli`), only without the settings page.

```
nmcli connection up Tailscale      # same as `tailscale up`
nmcli connection down Tailscale    # same as `tailscale down`
```

## How it works

Two parts:

| Part | What it is |
|------|------------|
| `src/nm-tailscale-service` | NetworkManager VPN service plugin (Python, libnm). Started by NetworkManager when the connection is switched on. Applies the connection's settings as Tailscale preferences, does what `tailscale up` / `down` do via tailscaled's local API, reports the `100.x` / `fd7a:…` addresses to NetworkManager, and starts the sign-in when needed. |
| `plasma/` | plasma-nm UI plugin (C++/Qt). The settings page and the sign-in dialog. |

Tailscale keeps managing its own `tailscale0` interface. Settings that are not
stored in the connection are left alone.

## Requirements

* NetworkManager, and Tailscale installed: https://tailscale.com/download/linux
  (on SteamOS: [deck-tailscale](https://github.com/tailscale-dev/deck-tailscale))
* Python 3 with PyGObject and the NM typelib (the installer offers to install them)
* For the Plasma page: KDE Plasma 6 with plasma-nm. The installer builds it, so it
  needs a C++ compiler and the Qt6/KF6 development packages. It offers to install
  them on Debian/Ubuntu/KDE neon (apt), Fedora (dnf), openSUSE (zypper) and Arch
  (pacman). On SteamOS it builds in a distrobox container instead.

## Install

### KDE neon: package

Download `network-manager-tailscale_*.deb` from
[Releases](https://github.com/metallcorn/nm-tailscale/releases) and install it:

```
sudo apt install ./network-manager-tailscale_*.deb
```

The package adds its apt repository (https://metallcorn.github.io/nm-tailscale),
so later versions arrive through Discover and `apt upgrade` like any other
update. Removing the package keeps the repository; `apt purge` removes it too.

Each package is built for one Plasma release (the version says which, e.g.
`0.1.1+plasma6.8.4`). GitHub rebuilds it every week for the Plasma in KDE neon.
If Plasma arrives before the matching package, the settings page switches
itself off until the update is installed; connecting and disconnecting keep
working. To build the package yourself on a Debian-based system with Plasma 6:
`packaging/deb/build.sh` (build dependencies are listed at its top).

### Any distribution: installer

```
git clone https://github.com/metallcorn/nm-tailscale
cd nm-tailscale
./install.sh            # as your normal user; it asks for sudo when needed
```

Then: **System Settings → Wi-Fi & Networking → + → Tailscale**.

Options (`./install.sh --help`): `--no-plasma`, `--no-sync`,
`--create-connection`, `--yes`.

Uninstall: `./uninstall.sh`. Tailscale itself is not touched.

Where things go:

* regular distributions: `/usr/lib/...`, next to plasma-nm's own plugins;
* read-only `/usr` (SteamOS, Fedora Atomic): `/etc/NetworkManager/VPN`,
  `/etc/dbus-1/system.d`, `/var/lib/nm-tailscale`, plus
  `/etc/xdg/plasma-workspace/env/nm-tailscale.sh` so Plasma finds the plugin.
  On SteamOS the files in `/etc` are added to `/etc/atomic-update.conf.d`, so
  system updates keep them. Log out and back in once after installing.

### After Plasma updates

plasma-nm has no stable public interface for VPN plugins, so the settings page
is built for the installed plasma-nm version. Bug-fix updates (6.7.3 → 6.7.4)
keep working. After a feature update (6.7 → 6.8) the page is switched off at the
next boot (the on/off toggle keeps working) and `./install.sh` rebuilds it.
The long-term fix is to get the plugin into plasma-nm itself.

## Troubleshooting

```
journalctl -t nm-tailscale                       # service plugin log
journalctl -b | grep -i tailscale                # NetworkManager's side
```

* "this device is waiting for approval": approve it in the Tailscale admin console.
* The Tailscale entry is missing under "+" on SteamOS: log out and back in.

## Development

* `tests/run.sh` drives the service plugin like NetworkManager does, against a
  fake tailscaled on a private D-Bus bus. No root needed.
* `tools/build-plasma.sh [--box NAME]` builds the Plasma plugin;
  `tools/steamos-build-env.sh` creates the SteamOS build container with SteamOS's
  own package versions.
* `tools/preview` renders the settings page and sign-in dialog to PNG files
  (offscreen) against the fake tailscaled.

## License

MIT
