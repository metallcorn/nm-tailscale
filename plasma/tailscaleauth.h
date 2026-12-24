/*
    SPDX-FileCopyrightText: 2026 metallcorn
    SPDX-License-Identifier: MIT
*/

#ifndef PLASMA_NM_TAILSCALE_AUTH_H
#define PLASMA_NM_TAILSCALE_AUTH_H

#include <NetworkManagerQt/VpnSetting>

#include "settingwidget.h"

class QLabel;
class QTimer;

/**
 * Shown by Plasma's secret agent when nm-tailscale-service reports that the
 * device has to sign in. Offers the sign-in link and closes itself as soon as
 * tailscaled reports that the sign-in went through.
 */
class TailscaleAuthWidget : public SettingWidget
{
    Q_OBJECT
public:
    explicit TailscaleAuthWidget(const NetworkManager::VpnSetting::Ptr &setting, const QStringList &hints, QWidget *parent = nullptr);
    ~TailscaleAuthWidget() override;
    QVariantMap setting() const override;

private:
    void poll();

    QString m_authUrl;
    QLabel *m_state;
    QTimer *m_timer;
};

#endif
