/*
    SPDX-FileCopyrightText: 2026 metallcorn
    SPDX-License-Identifier: MIT
*/

#include "tailscaleauth.h"

#include "nm-tailscale-service.h"
#include "tailscaleapi.h"

#include <KLocalizedString>

#include <QDesktopServices>
#include <QDialog>
#include <QLabel>
#include <QPushButton>
#include <QTimer>
#include <QUrl>
#include <QVBoxLayout>

TailscaleAuthWidget::TailscaleAuthWidget(const NetworkManager::VpnSetting::Ptr &setting, const QStringList &hints, QWidget *parent)
    : SettingWidget(setting, hints, parent)
    , m_timer(new QTimer(this))
{
    for (const QString &hint : hints) {
        if (hint.startsWith(QLatin1String(NM_TAILSCALE_HINT_AUTH_URL))) {
            m_authUrl = hint.mid(qstrlen(NM_TAILSCALE_HINT_AUTH_URL));
        }
    }

    auto layout = new QVBoxLayout(this);
    layout->setContentsMargins(0, 0, 0, 0);

    auto intro = new QLabel(i18n("This device has to be signed in to Tailscale. "
                                 "Open the sign-in page, sign in with your account and come back: "
                                 "the connection continues on its own."),
                            this);
    intro->setWordWrap(true);
    layout->addWidget(intro);

    auto open = new QPushButton(QIcon::fromTheme(QStringLiteral("internet-web-browser")), i18n("Open Sign-in Page"), this);
    open->setEnabled(!m_authUrl.isEmpty());
    connect(open, &QPushButton::clicked, this, [this] {
        QDesktopServices::openUrl(QUrl(m_authUrl));
    });
    layout->addWidget(open, 0, Qt::AlignLeft);

    auto link = new QLabel(this);
    link->setTextFormat(Qt::RichText);
    link->setTextInteractionFlags(Qt::TextBrowserInteraction);
    link->setOpenExternalLinks(true);
    link->setWordWrap(true);
    link->setText(QStringLiteral("<a href=\"%1\">%1</a>").arg(m_authUrl.toHtmlEscaped()));
    layout->addWidget(link);

    m_state = new QLabel(i18n("Waiting for sign-in…"), this);
    layout->addWidget(m_state);

    connect(m_timer, &QTimer::timeout, this, &TailscaleAuthWidget::poll);
    m_timer->start(1500);

    KAcceleratorManager::manage(this);
}

TailscaleAuthWidget::~TailscaleAuthWidget() = default;

void TailscaleAuthWidget::poll()
{
    const QJsonObject status = TailscaleApi::get(QStringLiteral("status"));
    const QString state = status.value(QLatin1String("BackendState")).toString();

    if (state == QLatin1String("NeedsMachineAuth")) {
        m_state->setText(i18n("Signed in. The device now has to be approved in the Tailscale admin console."));
        return;
    }
    if (state != QLatin1String("Running") && state != QLatin1String("Starting")) {
        return;
    }

    m_timer->stop();
    m_state->setText(i18n("Signed in."));
    // Hand the (empty) answer back to NetworkManager, which then continues.
    if (auto dialog = qobject_cast<QDialog *>(window())) {
        QTimer::singleShot(600, dialog, &QDialog::accept);
    }
}

QVariantMap TailscaleAuthWidget::setting() const
{
    // Tailscale keeps its credentials itself; nothing is stored in NetworkManager.
    QVariantMap secretData;
    secretData.insert(QStringLiteral("secrets"), QVariant::fromValue<NMStringMap>(NMStringMap()));
    return secretData;
}

#include "moc_tailscaleauth.cpp"
