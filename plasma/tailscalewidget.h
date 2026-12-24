/*
    SPDX-FileCopyrightText: 2026 metallcorn
    SPDX-License-Identifier: MIT
*/

#ifndef PLASMA_NM_TAILSCALE_WIDGET_H
#define PLASMA_NM_TAILSCALE_WIDGET_H

#include <NetworkManagerQt/VpnSetting>

#include <QJsonObject>

#include "settingwidget.h"

class QCheckBox;
class QComboBox;
class QLabel;
class QLineEdit;

class TailscaleWidget : public SettingWidget
{
    Q_OBJECT
public:
    explicit TailscaleWidget(const NetworkManager::VpnSetting::Ptr &setting, QWidget *parent = nullptr, Qt::WindowFlags f = {});
    ~TailscaleWidget() override;

    void loadConfig(const NetworkManager::Setting::Ptr &setting) override;
    QVariantMap setting() const override;

private:
    void refreshStatus();
    void updateEnabled();
    void selectExitNode(const QString &ip);

    NetworkManager::VpnSetting::Ptr m_setting;
    QJsonObject m_prefs;

    QLabel *m_status;
    QComboBox *m_exitNode;
    QCheckBox *m_exitNodeAllowLan;
    QLineEdit *m_hostname;
    QCheckBox *m_acceptDns;
    QCheckBox *m_acceptRoutes;
    QCheckBox *m_advertiseExitNode;
    QCheckBox *m_ssh;
    QCheckBox *m_shieldsUp;
    QLineEdit *m_loginServer;
};

#endif
