/*
    SPDX-FileCopyrightText: 2026 metallcorn
    SPDX-License-Identifier: MIT

    Read-only access to tailscaled's local API. Any local user may read
    status and preferences; changes are made by nm-tailscale-service as root.
*/

#ifndef PLASMA_NM_TAILSCALE_API_H
#define PLASMA_NM_TAILSCALE_API_H

#include <QJsonObject>
#include <QList>
#include <QString>

namespace TailscaleApi
{
/** GET /localapi/v0/<path>. Returns an empty object and sets @p error on failure. */
QJsonObject get(const QString &path, QString *error = nullptr);

struct ExitNode {
    QString name;
    QString ip; // first Tailscale IPv4 (or IPv6) address
    bool online = false;
};

/** Peers that offer themselves as exit nodes, sorted by name. */
QList<ExitNode> exitNodes(const QJsonObject &status);

/** Short machine name from a peer/self entry ("laptop", not "laptop.tail123.ts.net."). */
QString nodeName(const QJsonObject &node);
}

#endif
