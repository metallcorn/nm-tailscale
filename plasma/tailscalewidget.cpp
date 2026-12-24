/*
    SPDX-FileCopyrightText: 2026 metallcorn
    SPDX-License-Identifier: MIT
*/

#include "tailscalewidget.h"

#include "nm-tailscale-service.h"
#include "tailscaleapi.h"

#include <KLocalizedString>

#include <QCheckBox>
#include <QComboBox>
#include <QDBusMetaType>
#include <QFormLayout>
#include <QGroupBox>
#include <QHostInfo>
#include <QJsonArray>
#include <QLabel>
#include <QLineEdit>
#include <QVBoxLayout>

namespace
{
QString yesNo(bool value)
{
    return value ? QStringLiteral("yes") : QStringLiteral("no");
}

// Value from the connection if it was ever saved, else Tailscale's current
// preference, else Tailscale's default.
bool boolValue(const NMStringMap &data, const char *key, const QJsonObject &prefs, const char *prefKey, bool fallback)
{
    const QString value = data.value(QLatin1String(key));
    if (!value.isEmpty()) {
        return value == QLatin1String("yes");
    }
    const QJsonValue pref = prefs.value(QLatin1String(prefKey));
    return pref.isBool() ? pref.toBool() : fallback;
}

bool advertisesExitNode(const QJsonObject &prefs)
{
    const QJsonArray routes = prefs.value(QLatin1String("AdvertiseRoutes")).toArray();
    for (const QJsonValue &route : routes) {
        if (route.toString() == QLatin1String("0.0.0.0/0") || route.toString() == QLatin1String("::/0")) {
            return true;
        }
    }
    return false;
}
}

TailscaleWidget::TailscaleWidget(const NetworkManager::VpnSetting::Ptr &setting, QWidget *parent, Qt::WindowFlags f)
    : SettingWidget(setting, parent, f)
    , m_setting(setting)
{
    qDBusRegisterMetaType<NMStringMap>();

    auto layout = new QVBoxLayout(this);
    layout->setContentsMargins(0, 0, 0, 0);

    m_status = new QLabel(this);
    m_status->setWordWrap(true);
    m_status->setTextFormat(Qt::RichText);
    layout->addWidget(m_status);

    // ---- routing through another device
    auto exitBox = new QGroupBox(i18n("Exit node"), this);
    auto exitForm = new QFormLayout(exitBox);
    m_exitNode = new QComboBox(exitBox);
    m_exitNode->setToolTip(i18n("Send all internet traffic of this device through another device of your tailnet."));
    exitForm->addRow(i18n("Use exit node:"), m_exitNode);
    m_exitNodeAllowLan = new QCheckBox(i18n("Allow access to the local network"), exitBox);
    m_exitNodeAllowLan->setToolTip(i18n("Keep printers, NAS and other devices of the local network reachable while an exit node is used."));
    exitForm->addRow(QString(), m_exitNodeAllowLan);
    layout->addWidget(exitBox);

    // ---- this device
    auto deviceBox = new QGroupBox(i18n("This device"), this);
    auto deviceForm = new QFormLayout(deviceBox);
    m_hostname = new QLineEdit(deviceBox);
    m_hostname->setPlaceholderText(QHostInfo::localHostName());
    m_hostname->setToolTip(i18n("Name of this device in the tailnet. Leave empty to use the computer's host name."));
    deviceForm->addRow(i18n("Device name:"), m_hostname);
    m_acceptDns = new QCheckBox(i18n("Use Tailscale DNS (MagicDNS)"), deviceBox);
    m_acceptDns->setToolTip(i18n("Reach other devices by name and use the DNS settings of your tailnet."));
    deviceForm->addRow(QString(), m_acceptDns);
    m_acceptRoutes = new QCheckBox(i18n("Accept subnet routes from other devices"), deviceBox);
    deviceForm->addRow(QString(), m_acceptRoutes);
    m_advertiseExitNode = new QCheckBox(i18n("Offer this device as an exit node"), deviceBox);
    m_advertiseExitNode->setToolTip(i18n("Let other devices route their internet traffic through this one. "
                                         "It must also be approved in the Tailscale admin console."));
    deviceForm->addRow(QString(), m_advertiseExitNode);
    m_ssh = new QCheckBox(i18n("Allow Tailscale SSH to this device"), deviceBox);
    deviceForm->addRow(QString(), m_ssh);
    m_shieldsUp = new QCheckBox(i18n("Block incoming connections"), deviceBox);
    m_shieldsUp->setToolTip(i18n("Other devices cannot connect to this one, but this device can still reach them (\"shields up\")."));
    deviceForm->addRow(QString(), m_shieldsUp);
    layout->addWidget(deviceBox);

    // ---- advanced
    auto advancedBox = new QGroupBox(i18n("Advanced"), this);
    auto advancedForm = new QFormLayout(advancedBox);
    m_loginServer = new QLineEdit(advancedBox);
    m_loginServer->setPlaceholderText(i18n("Tailscale (default)"));
    m_loginServer->setToolTip(i18n("URL of a self-hosted coordination server such as Headscale. "
                                   "Changing it signs this device out of its current tailnet."));
    advancedForm->addRow(i18n("Coordination server:"), m_loginServer);
    layout->addWidget(advancedBox);

    layout->addStretch();

    connect(m_exitNode, &QComboBox::currentIndexChanged, this, &TailscaleWidget::updateEnabled);

    refreshStatus();

    watchChangedSetting();
    KAcceleratorManager::manage(this);

    loadConfig(setting);
}

TailscaleWidget::~TailscaleWidget() = default;

void TailscaleWidget::refreshStatus()
{
    QString error;
    const QJsonObject status = TailscaleApi::get(QStringLiteral("status"), &error);
    m_prefs = TailscaleApi::get(QStringLiteral("prefs"));

    m_exitNode->clear();
    m_exitNode->addItem(i18nc("@item:inlistbox no exit node", "None"), QString());

    if (status.isEmpty()) {
        m_status->setText(i18n("Tailscale is not running on this computer (%1). "
                               "Install Tailscale and start the tailscaled service to use this connection.",
                               error.toHtmlEscaped()));
        return;
    }

    const QString state = status.value(QLatin1String("BackendState")).toString();
    const QJsonObject self = status.value(QLatin1String("Self")).toObject();
    const QString tailnet = status.value(QLatin1String("CurrentTailnet")).toObject().value(QLatin1String("Name")).toString();

    if (state == QLatin1String("NeedsLogin") || state == QLatin1String("NoState")) {
        m_status->setText(i18n("This device is not signed in to Tailscale. You will be asked to sign in when you connect."));
    } else if (state == QLatin1String("NeedsMachineAuth")) {
        m_status->setText(i18n("This device is waiting for approval in the Tailscale admin console."));
    } else if (!tailnet.isEmpty()) {
        m_status->setText(i18n("Signed in as <b>%1</b> in tailnet <b>%2</b>.",
                               TailscaleApi::nodeName(self).toHtmlEscaped(),
                               tailnet.toHtmlEscaped()));
    } else {
        m_status->setText(i18n("Signed in as <b>%1</b>.", TailscaleApi::nodeName(self).toHtmlEscaped()));
    }

    // ---- what the applet cannot show for VPN plugins
    if (state == QLatin1String("Running")) {
        QStringList addresses;
        const QJsonArray ips = self.value(QLatin1String("TailscaleIPs")).toArray();
        for (const QJsonValue &ip : ips) {
            addresses << ip.toString().toHtmlEscaped();
        }
        QString dnsName = self.value(QLatin1String("DNSName")).toString();
        if (dnsName.endsWith(QLatin1Char('.'))) {
            dnsName.chop(1);
        }
        int online = 0;
        const QJsonObject peers = status.value(QLatin1String("Peer")).toObject();
        for (const QJsonValue &peer : peers) {
            online += peer.toObject().value(QLatin1String("Online")).toBool() ? 1 : 0;
        }
        QStringList lines{m_status->text()};
        lines << i18n("Addresses: %1", addresses.join(QLatin1String(", ")));
        if (!dnsName.isEmpty()) {
            lines << i18n("DNS name: %1", dnsName.toHtmlEscaped());
        }
        lines << i18n("Other devices online: %1 of %2", online, int(peers.size()));
        m_status->setText(lines.join(QLatin1String("<br/>")));
        m_status->setTextInteractionFlags(Qt::TextSelectableByMouse);
    }

    const auto nodes = TailscaleApi::exitNodes(status);
    for (const auto &node : nodes) {
        const QString label = node.online ? i18nc("exit node: name (ip)", "%1 (%2)", node.name, node.ip)
                                          : i18nc("exit node: name (ip), offline", "%1 (%2), offline", node.name, node.ip);
        m_exitNode->addItem(label, node.ip);
    }
}

void TailscaleWidget::selectExitNode(const QString &ip)
{
    if (ip.isEmpty()) {
        m_exitNode->setCurrentIndex(0);
        return;
    }
    int index = m_exitNode->findData(ip);
    if (index < 0) {
        m_exitNode->addItem(i18nc("exit node that is not in the tailnet right now", "%1 (not available)", ip), ip);
        index = m_exitNode->count() - 1;
    }
    m_exitNode->setCurrentIndex(index);
}

void TailscaleWidget::loadConfig(const NetworkManager::Setting::Ptr &setting)
{
    Q_UNUSED(setting)
    const NMStringMap data = m_setting ? m_setting->data() : NMStringMap();

    if (data.contains(QLatin1String(NM_TAILSCALE_KEY_EXIT_NODE))) {
        selectExitNode(data.value(QLatin1String(NM_TAILSCALE_KEY_EXIT_NODE)));
    } else {
        selectExitNode(m_prefs.value(QLatin1String("ExitNodeIP")).toString());
    }

    m_exitNodeAllowLan->setChecked(
        boolValue(data, NM_TAILSCALE_KEY_EXIT_NODE_ALLOW_LAN, m_prefs, "ExitNodeAllowLANAccess", false));
    m_acceptDns->setChecked(boolValue(data, NM_TAILSCALE_KEY_ACCEPT_DNS, m_prefs, "CorpDNS", true));
    m_acceptRoutes->setChecked(boolValue(data, NM_TAILSCALE_KEY_ACCEPT_ROUTES, m_prefs, "RouteAll", false));
    m_ssh->setChecked(boolValue(data, NM_TAILSCALE_KEY_SSH, m_prefs, "RunSSH", false));
    m_shieldsUp->setChecked(boolValue(data, NM_TAILSCALE_KEY_SHIELDS_UP, m_prefs, "ShieldsUp", false));

    const QString advertise = data.value(QLatin1String(NM_TAILSCALE_KEY_ADVERTISE_EXIT_NODE));
    m_advertiseExitNode->setChecked(advertise.isEmpty() ? advertisesExitNode(m_prefs) : advertise == QLatin1String("yes"));

    m_hostname->setText(data.contains(QLatin1String(NM_TAILSCALE_KEY_HOSTNAME)) ? data.value(QLatin1String(NM_TAILSCALE_KEY_HOSTNAME))
                                                                                  : m_prefs.value(QLatin1String("Hostname")).toString());

    QString loginServer = data.value(QLatin1String(NM_TAILSCALE_KEY_LOGIN_SERVER));
    if (loginServer.isEmpty()) {
        loginServer = m_prefs.value(QLatin1String("ControlURL")).toString();
    }
    if (loginServer.contains(QLatin1String("controlplane.tailscale.com")) || loginServer.contains(QLatin1String("login.tailscale.com"))) {
        loginServer.clear();
    }
    m_loginServer->setText(loginServer);

    updateEnabled();
}

void TailscaleWidget::updateEnabled()
{
    const bool usesExitNode = !m_exitNode->currentData().toString().isEmpty();
    m_exitNodeAllowLan->setEnabled(usesExitNode);
    // tailscaled refuses to use an exit node and be one at the same time
    m_advertiseExitNode->setEnabled(!usesExitNode);
    if (usesExitNode) {
        m_advertiseExitNode->setChecked(false);
    }
}

QVariantMap TailscaleWidget::setting() const
{
    NetworkManager::VpnSetting setting;
    setting.setServiceType(QLatin1String(NM_DBUS_SERVICE_TAILSCALE));

    NMStringMap data;
    data.insert(QLatin1String(NM_TAILSCALE_KEY_EXIT_NODE), m_exitNode->currentData().toString());
    data.insert(QLatin1String(NM_TAILSCALE_KEY_EXIT_NODE_ALLOW_LAN), yesNo(m_exitNodeAllowLan->isChecked()));
    data.insert(QLatin1String(NM_TAILSCALE_KEY_ACCEPT_DNS), yesNo(m_acceptDns->isChecked()));
    data.insert(QLatin1String(NM_TAILSCALE_KEY_ACCEPT_ROUTES), yesNo(m_acceptRoutes->isChecked()));
    data.insert(QLatin1String(NM_TAILSCALE_KEY_ADVERTISE_EXIT_NODE), yesNo(m_advertiseExitNode->isChecked()));
    data.insert(QLatin1String(NM_TAILSCALE_KEY_SSH), yesNo(m_ssh->isChecked()));
    data.insert(QLatin1String(NM_TAILSCALE_KEY_SHIELDS_UP), yesNo(m_shieldsUp->isChecked()));
    data.insert(QLatin1String(NM_TAILSCALE_KEY_HOSTNAME), m_hostname->text().trimmed());
    if (!m_loginServer->text().trimmed().isEmpty()) {
        data.insert(QLatin1String(NM_TAILSCALE_KEY_LOGIN_SERVER), m_loginServer->text().trimmed());
    }

    setting.setData(data);
    return setting.toMap();
}

#include "moc_tailscalewidget.cpp"
