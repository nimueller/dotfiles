import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland

// The screen-sharing picker, in place of hyprland-share-picker: when an app
// asks to share the screen, xdg-desktop-portal-hyprland runs share-picker
// (pkgs/scripts/share-picker.py), which opens this over IPC with the
// monitors and windows it may share. Each shows as a picture, taken once as
// the picker opens. Click or arrow keys to choose, Enter or a double click
// to share, Escape to cancel; the switch lets the app share the same again
// later without asking (a restore token).
//
// Part of the overview's process (overview.qml), which has the GPU for the
// pictures. The answer goes into the file share-picker waits for:
// { choice: "screen:DP-1" | "window:<handle>" | "", allowToken }
Scope {
    id: root

    // From share-picker: { windows: [{ handle, app, title, address }],
    // outputs: [{ name, x, y, width, height }], allowToken, answer }
    property var request: null
    property bool allowToken: false
    property int selected: 0

    readonly property var choices: request === null ? [] : screenChoices().concat(windowChoices())

    function open(requestJson) {
        let parsed;
        try {
            parsed = JSON.parse(requestJson);
        } catch (error) {
            console.warn("share picker: request isn't JSON");
            return;
        }
        if (request !== null) {
            // A second app asking while the first one's picker is open
            answer("");
        }
        Hyprland.refreshToplevels();
        allowToken = parsed.allowToken;
        selected = 0;
        request = parsed;
    }

    function answer(choice) {
        answerFile.path = request.answer;
        answerFile.setText(JSON.stringify({
            choice: choice,
            allowToken: allowToken
        }));
        request = null;
    }

    function share() {
        const choice = choices[selected];
        if (choice === undefined) {
            return;
        }
        answer(choice.id);
    }

    function screenChoices() {
        return request.outputs.map(output => ({
                    id: `screen:${output.name}`,
                    source: Quickshell.screens.find(screen => screen.name === output.name) ?? null,
                    icon: "video-display",
                    title: output.name,
                    detail: `${output.width} × ${output.height}`
                }));
    }

    // The most recently used first, like the launcher's windows
    function windowChoices() {
        const windows = request.windows.map(window => windowChoice(window));
        return windows.sort((a, b) => a.recent - b.recent);
    }

    function windowChoice(window) {
        const toplevel = Hyprland.toplevels.values.find(candidate => candidate.address === window.address) ?? null;
        const entry = toplevel === null ? null : Windows.entry(toplevel);
        return {
            id: `window:${window.handle}`,
            source: toplevel?.wayland ?? null,
            icon: entry?.icon ?? "",
            title: window.title !== "" ? window.title : window.app,
            detail: entry?.name ?? window.app,
            recent: toplevel?.lastIpcObject?.focusHistoryID ?? Number.MAX_SAFE_INTEGER
        };
    }

    function move(step) {
        const count = choices.length;
        if (count === 0) {
            return;
        }
        selected = (selected + step + count) % count;
    }

    IpcHandler {
        target: "sharepicker"

        function open(request: string): void {
            root.open(request);
        }
    }

    FileView {
        id: answerFile

        printErrors: false
    }

    LazyLoader {
        active: root.request !== null

        PanelWindow {
            screen: Quickshell.screens.find(s => s.name === Hyprland.focusedMonitor?.name) ?? Quickshell.screens[0]
            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }
            exclusionMode: ExclusionMode.Ignore
            color: "transparent"

            WlrLayershell.namespace: "quickshell-share-picker"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

            Rectangle {
                id: backdrop

                anchors.fill: parent
                color: Theme.alpha(Theme.crust, 0.8)

                Rectangle {
                    anchors.centerIn: parent
                    width: Math.min(backdrop.width - 120, 1060)
                    height: Math.min(backdrop.height - 120, content.implicitHeight + 40)
                    radius: 14
                    color: Theme.base
                    border.width: 1
                    border.color: Theme.surface0

                    focus: true
                    Keys.onPressed: event => {
                        if (event.key === Qt.Key_Escape) {
                            root.answer("");
                        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                            root.share();
                        } else if (event.key === Qt.Key_Right || event.key === Qt.Key_Down || event.key === Qt.Key_Tab) {
                            root.move(1);
                        } else if (event.key === Qt.Key_Left || event.key === Qt.Key_Up || event.key === Qt.Key_Backtab) {
                            root.move(-1);
                        } else {
                            return;
                        }
                        event.accepted = true;
                    }

                    ColumnLayout {
                        id: content

                        anchors.fill: parent
                        anchors.margins: 20
                        spacing: 14

                        Header {
                            glyph: Theme.glyph(0xf0379) // 󰍹
                            accent: Theme.mauve
                            title: I18n.tr("Share your screen")
                        }

                        Flickable {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            implicitHeight: tiles.implicitHeight
                            contentHeight: tiles.implicitHeight
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds

                            Flow {
                                id: tiles

                                width: parent.width
                                spacing: 8

                                Repeater {
                                    model: root.choices

                                    delegate: ShareTile {
                                        required property var modelData
                                        required property int index

                                        source: modelData.source
                                        icon: modelData.icon
                                        title: modelData.title
                                        detail: modelData.detail
                                        selected: root.selected === index
                                        onClicked: root.selected = index
                                        onDoubleClicked: {
                                            root.selected = index;
                                            root.share();
                                        }
                                    }
                                }
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10

                            Switch {
                                checked: root.allowToken
                                accent: Theme.mauve
                                onToggled: root.allowToken = !root.allowToken
                            }
                            Label {
                                Layout.fillWidth: true
                                text: I18n.tr("Let the app share it again later without asking")
                                color: Theme.subtext0
                            }
                            IconButton {
                                text: I18n.tr("Cancel")
                                onClicked: root.answer("")
                            }
                            IconButton {
                                glyph: Theme.glyph(0xf0379) // 󰍹
                                text: I18n.tr("Share")
                                accent: Theme.mauve
                                active: root.choices.length > 0
                                onClicked: root.share()
                            }
                        }
                    }
                }
            }
        }
    }
}
