/*
    SPDX-FileCopyrightText: 2026 metallcorn
    SPDX-License-Identifier: MIT

    Loads the Tailscale VPN UI plugin the way plasma-nm does and saves its
    widgets as images. Development aid only.

    preview OUTDIR
*/

#include "vpnuiplugin.h"

#include <NetworkManagerQt/VpnSetting>

#include <QApplication>
#include <QDialog>
#include <QDir>
#include <QTimer>
#include <QVBoxLayout>

#include <cstdio>

static void save(QWidget *content, const QString &file, const QString &title)
{
    // kept alive on purpose: it owns the plugin widget, which is used later
    auto dialog = new QDialog;
    dialog->setWindowTitle(title);
    auto layout = new QVBoxLayout(dialog);
    layout->addWidget(content);
    dialog->resize(560, dialog->sizeHint().height());
    dialog->show();
    QApplication::processEvents();
    dialog->grab().save(file);
    std::printf("saved %s\n", qPrintable(file));
}

int main(int argc, char **argv)
{
    QApplication app(argc, argv);
    setvbuf(stdout, nullptr, _IONBF, 0);
    const QString out = argc > 1 ? QString::fromLocal8Bit(argv[1]) : QDir::currentPath();

    auto result = VpnUiPlugin::loadPluginForType(nullptr, QStringLiteral("org.freedesktop.NetworkManager.tailscale"));
    if (!result) {
        std::fprintf(stderr, "plugin not found: %s\n", qPrintable(result.errorText));
        return 1;
    }
    VpnUiPlugin *plugin = result.plugin;

    NetworkManager::VpnSetting::Ptr setting(new NetworkManager::VpnSetting);
    setting->setServiceType(QStringLiteral("org.freedesktop.NetworkManager.tailscale"));

    SettingWidget *editor = plugin->widget(setting, nullptr);
    save(editor, out + QStringLiteral("/editor.png"), QStringLiteral("Tailscale"));

    // round trip: what the editor stores in the connection
    const QVariantMap map = editor->setting();
    for (auto it = map.begin(); it != map.end(); ++it) {
        std::printf("setting %s = %s\n", qPrintable(it.key()), qPrintable(it.value().toString()));
    }
    const NMStringMap data = qdbus_cast<NMStringMap>(map.value(QStringLiteral("data")));
    for (auto it = data.begin(); it != data.end(); ++it) {
        std::printf("data %s = %s\n", qPrintable(it.key()), qPrintable(it.value()));
    }

    SettingWidget *auth = plugin->askUser(setting, {QStringLiteral("x-tailscale-auth-url:https://login.tailscale.com/a/1a2b3c4d5e")}, nullptr);
    save(auth, out + QStringLiteral("/auth.png"), QStringLiteral("VPN secrets (tailscale) dialog"));
    return 0;
}
