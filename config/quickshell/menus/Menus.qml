pragma Singleton

import QtQuick
import Quickshell

// The bar menus and the windows opened from them (<name>.qml), inside the
// resident daemon: each is created when it opens and destroyed when it
// closes, so it starts fresh and nothing of it runs while it's closed, like
// an instance of its own, but it opens without starting quickshell (~1 s).
// The bar calls toggle(), `toggle.sh <name>` does it through IPC (daemon.qml).
//
// A menu can still run on its own (`qs -p audio.qml`, to try it out): then
// `hosted` is false, close() quits and toggle() goes through toggle.sh.
Singleton {
    id: root

    // One menu per line: qmlformat would join the list into one line
    // qmlformat off
    readonly property var names: [
        "audio",
        "battery",
        "battery-history",
        "bluetooth",
        "calendar",
        "cleanup",
        "disks",
        "kdeconnect",
        "keybinds",
        "network",
        "power",
        "scan",
        "settings",
        "system",
        "updates",
        "window"
    ]
    // qmlformat on

    // Set by daemon.qml
    property bool hosted: false

    // The page Machine Settings (settings.qml) opens on, for whoever opens it;
    // it takes it and sets it back to ""
    property string settingsPage: ""

    property var loaders: ({}) // name → LazyLoader
    property var closedAt: ({}) // name → ms

    function isOpen(name) {
        return !!loaders[name]?.active;
    }

    function toggle(name) {
        if (!hosted) {
            Quickshell.execDetached([Quickshell.shellPath("toggle.sh"), name]);
            return;
        }
        const loader = loaders[name];
        if (!loader) {
            return;
        }
        if (loader.active) {
            // Popups fade their focus out first (Popup.qml)
            if (typeof loader.item?.close === "function") {
                loader.item.close();
            } else {
                close(name);
            }
        } else if (!justClosed(closedAt[name] ?? 0)) {
            loader.active = true;
        }
    }

    // Whether a menu closed at `closedAt` (Date.now()) closed under 400 ms ago,
    // through the focus grab of a click on its bar icon: that click's toggle
    // mustn't reopen it. A time in the future means the clock was set back
    // since (NTP correcting a clock that was ahead at boot): that close is long
    // ago, or the menu would stay shut until the clock caught up.
    function justClosed(closedAt) {
        const elapsed = Date.now() - closedAt;
        return elapsed >= 0 && elapsed < 400;
    }

    // Opens it, or leaves it open
    function open(name) {
        if (!hosted) {
            Quickshell.execDetached([Quickshell.shellPath("toggle.sh"), name]);
            return;
        }
        const loader = loaders[name];
        if (loader && !loader.active) {
            loader.active = true;
        }
    }

    // Destroyed once the handler that closes it has returned
    function close(name) {
        if (!hosted) {
            Qt.callLater(Qt.quit);
            return;
        }
        closedAt = Object.assign({}, closedAt, {
            [name]: Date.now()
        });
        Qt.callLater(() => {
            if (loaders[name]) {
                loaders[name].active = false;
            }
        });
    }

    Variants {
        model: root.names

        delegate: LazyLoader {
            required property string modelData

            source: Qt.resolvedUrl(`${modelData}.qml`)
            Component.onCompleted: root.loaders = Object.assign({}, root.loaders, {
                [modelData]: this
            })
        }
    }
}
