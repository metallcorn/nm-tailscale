/*
    SPDX-FileCopyrightText: 2026 metallcorn
    SPDX-License-Identifier: MIT
*/

#include "tailscaleapi.h"

#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QLocalSocket>
#include <QStringList>

#include <algorithm>

namespace
{
const QStringList socketPaths = {QStringLiteral("/run/tailscale/tailscaled.sock"), QStringLiteral("/var/run/tailscale/tailscaled.sock")};
constexpr int timeoutMs = 1500;
}

QJsonObject TailscaleApi::get(const QString &path, QString *error)
{
    QString lastError = QStringLiteral("tailscaled is not running");

    QStringList paths = socketPaths;
    // Same override as nm-tailscale-service; used by tests and the preview tool.
    const QString override = qEnvironmentVariable("NM_TAILSCALE_SOCKET");
    if (!override.isEmpty()) {
        paths = {override};
    }

    for (const QString &socketPath : std::as_const(paths)) {
        if (!QFileInfo::exists(socketPath)) {
            continue;
        }
        QLocalSocket socket;
        socket.connectToServer(socketPath);
        if (!socket.waitForConnected(timeoutMs)) {
            lastError = socket.errorString();
            continue;
        }
        // HTTP/1.0: the server closes the connection after the reply and
        // does not use chunked encoding, so reading until EOF is enough.
        const QByteArray request = "GET /localapi/v0/" + path.toLatin1()
            + " HTTP/1.0\r\nHost: local-tailscaled.sock\r\nSec-Tailscale: localapi\r\n\r\n";
        socket.write(request);
        socket.waitForBytesWritten(timeoutMs);

        QByteArray reply;
        while (socket.state() == QLocalSocket::ConnectedState && socket.waitForReadyRead(timeoutMs)) {
            reply += socket.readAll();
        }
        reply += socket.readAll();

        const int headerEnd = reply.indexOf("\r\n\r\n");
        if (headerEnd < 0) {
            lastError = QStringLiteral("no reply from tailscaled");
            continue;
        }
        const QByteArray statusLine = reply.left(reply.indexOf("\r\n"));
        const QByteArray body = reply.mid(headerEnd + 4);
        if (!statusLine.contains(" 200 ")) {
            lastError = QString::fromUtf8(statusLine + ": " + body.trimmed());
            continue;
        }
        const QJsonDocument doc = QJsonDocument::fromJson(body);
        if (!doc.isObject()) {
            lastError = QStringLiteral("unexpected reply from tailscaled");
            continue;
        }
        if (error) {
            error->clear();
        }
        return doc.object();
    }

    if (error) {
        *error = lastError;
    }
    return {};
}

QString TailscaleApi::nodeName(const QJsonObject &node)
{
    QString name = node.value(QLatin1String("DNSName")).toString().section(QLatin1Char('.'), 0, 0);
    if (name.isEmpty()) {
        name = node.value(QLatin1String("HostName")).toString();
    }
    return name;
}

QList<TailscaleApi::ExitNode> TailscaleApi::exitNodes(const QJsonObject &status)
{
    QList<ExitNode> nodes;
    const QJsonObject peers = status.value(QLatin1String("Peer")).toObject();
    for (auto it = peers.begin(); it != peers.end(); ++it) {
        const QJsonObject peer = it.value().toObject();
        if (!peer.value(QLatin1String("ExitNodeOption")).toBool()) {
            continue;
        }
        ExitNode node;
        node.name = nodeName(peer);
        node.online = peer.value(QLatin1String("Online")).toBool();
        const QJsonArray ips = peer.value(QLatin1String("TailscaleIPs")).toArray();
        for (const QJsonValue &ip : ips) {
            if (node.ip.isEmpty() || !ip.toString().contains(QLatin1Char(':'))) {
                node.ip = ip.toString();
                if (!node.ip.contains(QLatin1Char(':'))) {
                    break;
                }
            }
        }
        if (!node.ip.isEmpty()) {
            nodes << node;
        }
    }
    std::sort(nodes.begin(), nodes.end(), [](const ExitNode &a, const ExitNode &b) {
        return QString::localeAwareCompare(a.name, b.name) < 0;
    });
    return nodes;
}
