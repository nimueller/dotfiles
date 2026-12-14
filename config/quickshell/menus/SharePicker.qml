import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland

// The screen-sharing picker, in place of hyprland-share-picker: when an app
// asks to share the screen, xdg-desktop-portal-hyprland runs share-picker
// (pkgs/scripts/share-picker.py), which opens this over IPC with the
// monitors and windows it may share, each kind in a section of its own.
// Each shows as a picture, taken once as the picker opens. Click or arrow keys to choose, Enter or a double click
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

    // The monitors first, then the windows: one list, so the arrow keys go
    // through both sections
    readonly property var choices: request === null ? [] : screenChoices().concat(windowChoices())
    readonly property int screenCount: request === null ? 0 : request.outputs.length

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
        Hyprland.refreshMonitors();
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

    // As the monitors stand on the desk: left to right, then top to bottom
    function screenChoices() {
        const outputs = request.outputs.slice().sort((a, b) => a.x - b.x || a.y - b.y);
        return outputs.map(output => screenChoice(output));
    }

    // "DP-1 (BenQ EL2870U)", "Whole screen · 1920 × 1080 (3840 × 2160)":
    // XDPH passes the size in logical pixels; the monitor's own pixels, and
    // its model, come from Hyprland
    function screenChoice(output) {
        const monitor = Hyprland.monitors.values.find(candidate => candidate.name === output.name)?.lastIpcObject ?? {};
        const model = monitor.model ?? "";
        const logical = `${output.width} × ${output.height}`;
        const physical = monitor.width !== undefined ? `${monitor.width} × ${monitor.height}` : logical;
        return {
            id: `screen:${output.name}`,
            source: Quickshell.screens.find(screen => screen.name === output.name) ?? null,
            icon: "video-display",
            title: model !== "" ? `${output.name} (${model})` : output.name,
            detail: physical !== logical ? I18n.tr("Whole screen · %1 (%2)", logical, physical) : I18n.tr("Whole screen · %1", logical)
        };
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

    // A heading with the number of choices, then their tiles: choices[first]
    // to choices[first + count - 1]
    component ShareSection: ColumnLayout {
        id: section

        property string glyph: ""
        property string title: ""
        property int first: 0
        property int count: 0

        // As many columns as fit tiles of at least minimumTileWidth, and
        // the tiles stretched to fill the row, so no gap is left at the end
        readonly property real minimumTileWidth: 220
        readonly property real tileSpacing: 8
        readonly property int columns: Math.max(1, Math.floor((width + tileSpacing) / (minimumTileWidth + tileSpacing)))
        readonly property real tileWidth: Math.floor((width - (columns - 1) * tileSpacing) / columns)

        Layout.fillWidth: true
        visible: count > 0
        spacing: 8

        RowLayout {
            spacing: 8

            Label {
                text: section.glyph
                font.pixelSize: 16
                color: Theme.mauve
            }
            Label {
                text: section.title
                font.pixelSize: 14
                font.bold: true
            }
            Label {
                text: section.count
                color: Theme.overlay1
            }
        }

        Flow {
            Layout.fillWidth: true
            spacing: section.tileSpacing

            Repeater {
                model: root.choices.slice(section.first, section.first + section.count)

                delegate: ShareTile {
                    required property var modelData
                    required property int index

                    readonly property int choice: section.first + index

                    source: modelData.source
                    icon: modelData.icon
                    title: modelData.title
                    detail: modelData.detail
                    tileWidth: section.tileWidth
                    selected: root.selected === choice
                    onClicked: root.selected = choice
                    onDoubleClicked: {
                        root.selected = choice;
                        root.share();
                    }
                }
            }
        }
    }

    IpcHandler {
        target: "sharepicker"

        function open(request: string): void {
            root.open(request);
        }

        // share-picker asks while it waits: false once this process was
        // restarted or the picker closed, so it stops waiting
        function pending(answer: string): bool {
            return root.request !== null && root.request.answer === answer;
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
                            glyph: Theme.glyph(0xf1483) // 󱒃
                            accent: Theme.mauve
                            title: I18n.tr("Share your screen")
                        }

                        Flickable {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            implicitHeight: sections.implicitHeight
                            contentHeight: sections.implicitHeight
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds

                            ColumnLayout {
                                id: sections

                                width: parent.width
                                spacing: 16

                                ShareSection {
                                    glyph: Theme.glyph(0xf0379) // 󰍹
                                    title: I18n.tr("Screens")
                                    first: 0
                                    count: root.screenCount
                                }
                                ShareSection {
                                    glyph: Theme.glyph(0xf05af) // 󰖯
                                    title: I18n.tr("App windows")
                                    first: root.screenCount
                                    count: root.choices.length - root.screenCount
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
                                glyph: Theme.glyph(0xf1483) // 󱒃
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
