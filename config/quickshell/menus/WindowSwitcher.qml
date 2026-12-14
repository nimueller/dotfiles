import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import Quickshell.Widgets

// ALT + Tab: switch between the windows of all workspaces, the most recently
// used first, so a single ALT + Tab goes back to the previous window. Hold
// ALT and press Tab again to go further (SHIFT + Tab back), let go of ALT to
// go to the chosen window, Escape to stay. The strip only shows when ALT is
// held a moment, so a quick ALT + Tab doesn't flash it.
//
// Part of daemon.qml; the keys send Hyprland events (keybinds.lua):
// "quickshell-switcher next|previous", and "commit" when ALT is let go.
// The order is kept here from the focus changes, not read from Hyprland's
// focus history as it opens: that only comes with a refresh, too late for a
// quick ALT + Tab.
Scope {
    id: root

    // Addresses of the windows, the most recently focused first
    property var recent: []
    property bool active: false
    property int selected: 0
    property bool shown: false
    // How long ALT has to stay down before the strip shows
    readonly property int showDelay: 150
    readonly property int tileWidth: 120
    readonly property int visibleTiles: 7

    readonly property var windows: {
        const all = Hyprland.toplevels.values.slice();
        return all.sort((a, b) => rank(a) - rank(b));
    }

    function rank(toplevel) {
        const position = recent.indexOf(toplevel.address);
        if (position >= 0) {
            return position;
        }
        // Not focused since the daemon started: after those that were, in
        // Hyprland's order
        return recent.length + (toplevel.lastIpcObject?.focusHistoryID ?? 1000);
    }

    function step(direction) {
        const count = windows.length;
        if (count === 0) {
            return;
        }
        if (!active) {
            start(direction);
            return;
        }
        selected = (selected + direction + count) % count;
    }

    // The first step from the focused window: the one used before it, or
    // the least recently used one backwards. Without a focused window (an
    // empty workspace) the most recent one comes first.
    function start(direction) {
        active = true;
        delay.restart();
        const hasFocusedFirst = windows[0] === Hyprland.activeToplevel;
        if (direction < 0) {
            selected = windows.length - 1;
        } else if (hasFocusedFirst) {
            selected = Math.min(1, windows.length - 1);
        } else {
            selected = 0;
        }
    }

    function commit() {
        if (!active) {
            return;
        }
        const window = windows[selected];
        close();
        if (window !== undefined) {
            Hyprland.dispatch(`hl.dsp.focus({ window = "address:0x${window.address}" })`);
        }
    }

    function close() {
        active = false;
        shown = false;
        delay.stop();
    }

    function remember(toplevel) {
        if (toplevel === null) {
            return;
        }
        const others = recent.filter(address => address !== toplevel.address);
        recent = [toplevel.address].concat(others);
    }

    function place(toplevel) {
        const workspace = toplevel.workspace?.name ?? "";
        if (workspace.startsWith("special:")) {
            return I18n.tr("%1 scratchpad", workspace.slice("special:".length));
        }
        return I18n.tr("workspace %1", workspace);
    }

    Component.onCompleted: Hyprland.refreshToplevels()

    Connections {
        target: Hyprland

        function onActiveToplevelChanged() {
            root.remember(Hyprland.activeToplevel);
        }

        function onRawEvent(event) {
            if (event.name !== "custom" || !event.data.startsWith("quickshell-switcher ")) {
                return;
            }
            const action = event.data.slice("quickshell-switcher ".length);
            if (action === "next") {
                root.step(1);
            } else if (action === "previous") {
                root.step(-1);
            } else if (action === "commit") {
                root.commit();
            }
        }
    }

    Timer {
        id: delay

        interval: root.showDelay
        onTriggered: root.shown = root.active
    }

    PanelWindow {
        screen: Quickshell.screens.find(s => s.name === Hyprland.focusedMonitor?.name) ?? Quickshell.screens[0]
        visible: root.shown
        implicitWidth: card.implicitWidth
        implicitHeight: card.implicitHeight
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore

        WlrLayershell.namespace: "quickshell-switcher"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

        Rectangle {
            id: card

            implicitWidth: Math.min(root.windows.length, root.visibleTiles) * root.tileWidth + 24
            implicitHeight: column.implicitHeight + 24
            radius: 14
            color: Theme.base
            border.width: 1
            border.color: Theme.surface0

            focus: true
            Keys.onEscapePressed: root.close()
            // Also when ALT comes up before Hyprland's release bind fires
            Keys.onReleased: event => {
                if (event.key === Qt.Key_Alt) {
                    root.commit();
                }
            }

            ColumnLayout {
                id: column

                anchors {
                    left: parent.left
                    right: parent.right
                    top: parent.top
                    margins: 12
                }
                spacing: 8

                ListView {
                    id: strip

                    Layout.fillWidth: true
                    Layout.preferredHeight: 92
                    orientation: ListView.Horizontal
                    clip: true
                    interactive: false
                    model: root.windows
                    currentIndex: root.selected
                    highlightMoveDuration: 80
                    preferredHighlightBegin: 0
                    preferredHighlightEnd: width
                    highlightRangeMode: ListView.ApplyRange

                    highlight: Rectangle {
                        radius: 10
                        color: Theme.alpha(Theme.lavender, 0.18)
                        border.width: 2
                        border.color: Theme.lavender
                    }

                    delegate: Item {
                        id: tile

                        required property var modelData
                        required property int index
                        readonly property var entry: Windows.entry(modelData)

                        width: root.tileWidth
                        height: strip.height

                        ColumnLayout {
                            anchors.centerIn: parent
                            width: parent.width - 16
                            spacing: 6

                            IconImage {
                                Layout.alignment: Qt.AlignHCenter
                                implicitSize: 48
                                readonly property string fallback: "application-x-executable"

                                source: Quickshell.iconPath(tile.entry?.icon || fallback, fallback)
                            }
                            Label {
                                Layout.fillWidth: true
                                horizontalAlignment: Text.AlignHCenter
                                text: tile.entry?.name ?? tile.modelData.lastIpcObject?.class ?? ""
                                font.pixelSize: 11
                                color: tile.index === root.selected ? Theme.lavender : Theme.subtext0
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            onClicked: {
                                root.selected = tile.index;
                                root.commit();
                            }
                        }
                    }
                }

                // The chosen window's title and where it is
                Label {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    readonly property var window: root.windows[root.selected] ?? null

                    text: window === null ? "" : `${window.title} · ${root.place(window)}`
                    font.bold: true
                }
            }
        }
    }
}
