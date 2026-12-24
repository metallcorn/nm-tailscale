/*
    SPDX-FileCopyrightText: 2026 metallcorn
    SPDX-License-Identifier: MIT
*/

#include "tailscale.h"
#include "tailscaleauth.h"
#include "tailscalewidget.h"

#include <KPluginFactory>

K_PLUGIN_CLASS_WITH_JSON(TailscaleUiPlugin, "plasmanetworkmanagement_tailscaleui.json")

TailscaleUiPlugin::TailscaleUiPlugin(QObject *parent, const QVariantList &)
    : VpnUiPlugin(parent)
{
}

TailscaleUiPlugin::~TailscaleUiPlugin() = default;

SettingWidget *TailscaleUiPlugin::widget(const NetworkManager::VpnSetting::Ptr &setting, QWidget *parent)
{
    return new TailscaleWidget(setting, parent);
}

SettingWidget *TailscaleUiPlugin::askUser(const NetworkManager::VpnSetting::Ptr &setting, const QStringList &hints, QWidget *parent)
{
    return new TailscaleAuthWidget(setting, hints, parent);
}

QString TailscaleUiPlugin::suggestedFileName(const NetworkManager::ConnectionSettings::Ptr &connection) const
{
    Q_UNUSED(connection)
    return {};
}

#include "tailscale.moc"

#include "moc_tailscale.cpp"
