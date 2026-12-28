pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Turning the screen with the device, and its brightness with the light
// (screen-sensors.py): which of them this machine has the sensors for, and
// the system menu's switches for them, on unless switched off.
Singleton {
    id: root

    readonly property bool canRotate: available.rotate === true
    readonly property bool canDim: available.brightness === true
    readonly property bool rotate: settings.rotate !== false
    readonly property bool dim: settings.brightness !== false

    property var available: ({})
    property var settings: ({})

    function set(key, on) {
        settings = Object.assign({}, settings, {
            [key]: on
        });
        settingsFile.setText(JSON.stringify(settings) + "\n");
    }

    function parse(text) {
        try {
            return JSON.parse(text) ?? {};
        } catch (e) {
            return {};
        }
    }

    // Prints the sensors there are, again when that changes
    Process {
        id: helper
        running: true
        command: ["/usr/bin/python3", Quickshell.shellPath("screen-sensors.py")]
        stdout: SplitParser {
            onRead: line => root.available = root.parse(line)
        }
        onExited: {
            root.available = {};
            restart.start();
        }
    }
    Timer {
        id: restart
        interval: 30000
        onTriggered: helper.running = true
    }
    FileView {
        id: settingsFile
        path: `${Quickshell.env("HOME")}/.local/state/quickshell-screen-sensors.json`
        printErrors: false
        onLoaded: root.settings = root.parse(text())
    }
}
