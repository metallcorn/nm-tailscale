/*
    SPDX-FileCopyrightText: 2026 metallcorn
    SPDX-License-Identifier: MIT

    Keys of the vpn.data map shared with nm-tailscale-service.
    Boolean values are "yes" / "no". A key that is missing means
    "leave Tailscale's own setting as it is".
*/

#ifndef NM_TAILSCALE_SERVICE_H
#define NM_TAILSCALE_SERVICE_H

#define NM_DBUS_SERVICE_TAILSCALE "org.freedesktop.NetworkManager.tailscale"

#define NM_TAILSCALE_KEY_EXIT_NODE "exit-node" /* IP of the exit node, "" = none */
#define NM_TAILSCALE_KEY_EXIT_NODE_ALLOW_LAN "exit-node-allow-lan"
#define NM_TAILSCALE_KEY_ACCEPT_DNS "accept-dns"
#define NM_TAILSCALE_KEY_ACCEPT_ROUTES "accept-routes"
#define NM_TAILSCALE_KEY_ADVERTISE_EXIT_NODE "advertise-exit-node"
#define NM_TAILSCALE_KEY_SSH "ssh"
#define NM_TAILSCALE_KEY_SHIELDS_UP "shields-up"
#define NM_TAILSCALE_KEY_HOSTNAME "hostname"
#define NM_TAILSCALE_KEY_LOGIN_SERVER "login-server"

/* Hint sent with SecretsRequired when the device has to sign in. */
#define NM_TAILSCALE_HINT_AUTH_URL "x-tailscale-auth-url:"

#endif
