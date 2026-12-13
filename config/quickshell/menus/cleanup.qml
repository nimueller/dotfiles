// Software rendering: as fast to open, a fraction of the memory (see daemon.qml)
//@ pragma Env QT_QUICK_BACKEND=software
import QtQuick
import QtQuick.Layouts
import Quickshell

// What can go from the disk, from the system menu: the trash and what comes
// back by itself (Cleanup.qml, cleanup.py), each with its size and a button.
// None of it can be undone, so a button asks once more before it clears. What
// has a list of contents (orphaned packages) opens it instead, and goes only
// with its own button there, never with "Clear all".
Popup {
    id: root

    name: "cleanup"
    atLeft: true
    cardWidth: 420

    readonly property var ready: Cleanup.items.filter(item => !item.blocked && !item.contents)
    readonly property real total: ready.reduce((sum, item) => sum + item.bytes, 0)
    property string confirming: "" // id or "all", until the timer runs out
    property string reviewing: "" // id of the item whose contents are open

    Component.onCompleted: Cleanup.refresh()

    function ask(key, clear) {
        if (confirming === key) {
            confirming = "";
            clear();
        } else {
            confirming = key;
            confirmTimer.restart();
        }
    }

    Timer {
        id: confirmTimer

        interval: 4000
        onTriggered: root.confirming = ""
    }

    Header {
        glyph: Theme.glyph(0xf00e2) // 󰃢
        title: I18n.tr("Clean up")
        badge: Cleanup.scanned ? I18n.tr("%1 free", Cleanup.size(Cleanup.free)) : ""
    }

    Label {
        Layout.fillWidth: true
        visible: Cleanup.scanned && Cleanup.scanning
        text: I18n.tr("Looking at the disk…")
        color: Theme.subtext0
        font.pixelSize: 11
    }

    Label {
        Layout.fillWidth: true
        visible: !Cleanup.items.length
        text: Cleanup.scanned ? I18n.tr("Nothing to clean up") : I18n.tr("Looking at the disk…")
        color: Theme.subtext0
    }

    Column {
        Layout.fillWidth: true
        spacing: 2

        Repeater {
            model: Cleanup.items

            delegate: ColumnLayout {
                id: entry

                required property var modelData
                readonly property bool cleaning: Cleanup.cleaning === modelData.id
                readonly property bool listed: !!modelData.contents
                readonly property bool open: root.reviewing === modelData.id

                width: parent.width
                spacing: 4

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Column {
                        Layout.fillWidth: true
                        Layout.topMargin: 4
                        Layout.bottomMargin: 4
                        spacing: 2

                        Label {
                            width: parent.width
                            text: `${entry.modelData.title} · ${Cleanup.size(entry.modelData.bytes)}`
                            font.bold: true
                        }
                        Label {
                            width: parent.width
                            text: entry.modelData.blocked || entry.modelData.detail
                            color: entry.modelData.blocked ? Theme.peach : Theme.overlay1
                            font.pixelSize: 11
                        }
                    }
                    IconButton {
                        visible: !entry.modelData.blocked
                        text: {
                            if (entry.cleaning) {
                                return I18n.tr("Clearing…");
                            }
                            if (entry.listed) {
                                return entry.open ? I18n.tr("Hide") : I18n.tr("Show");
                            }
                            if (root.confirming === entry.modelData.id) {
                                return I18n.tr("Sure?");
                            }
                            return I18n.tr("Clear");
                        }
                        accent: entry.listed ? Theme.lavender : Theme.red
                        active: entry.cleaning || entry.open || root.confirming === entry.modelData.id
                        onClicked: {
                            if (Cleanup.busy) {
                                return;
                            }
                            if (entry.listed) {
                                root.reviewing = entry.open ? "" : entry.modelData.id;
                            } else {
                                root.ask(entry.modelData.id, () => Cleanup.clean([entry.modelData.id]));
                            }
                        }
                    }
                }

                // The contents to look through before they go
                ListView {
                    id: contentsList

                    Layout.fillWidth: true
                    Layout.preferredHeight: Math.min(contentHeight, 240)
                    visible: entry.open
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    model: entry.open ? entry.modelData.contents : []

                    delegate: RowLayout {
                        required property var modelData

                        width: contentsList.width
                        spacing: 8

                        Label {
                            Layout.fillWidth: true
                            text: modelData[0]
                            font.pixelSize: 11
                        }
                        Label {
                            text: Cleanup.size(modelData[1])
                            color: Theme.overlay1
                            font.pixelSize: 11
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.bottomMargin: 4
                    visible: entry.open
                    spacing: 8

                    Label {
                        Layout.fillWidth: true
                        text: Cleanup.scanning ? I18n.tr("Looking at the disk…") : I18n.tr("Only these are removed")
                        color: Theme.overlay1
                        font.pixelSize: 11
                    }
                    // Only once the list is the current one
                    IconButton {
                        visible: !Cleanup.scanning
                        text: entry.cleaning ? I18n.tr("Clearing…") : I18n.tr("Remove %1", entry.modelData.contents?.length ?? 0)
                        accent: Theme.red
                        active: true
                        onClicked: if (!Cleanup.busy) {
                            const names = entry.modelData.contents.map(item => item[0]);
                            root.reviewing = "";
                            Cleanup.clean([entry.modelData.id], {
                                [entry.modelData.id]: names
                            });
                        }
                    }
                }
            }
        }
    }

    Label {
        Layout.fillWidth: true
        visible: !!Cleanup.error
        text: Cleanup.error
        color: Theme.red
        wrapMode: Text.WordWrap
        elide: Text.ElideNone
    }

    RowLayout {
        Layout.fillWidth: true
        Layout.topMargin: 4
        spacing: 6

        Item {
            Layout.fillWidth: true
        }
        IconButton {
            text: I18n.tr("Close")
            onClicked: root.close()
        }
        IconButton {
            visible: root.ready.length > 1
            glyph: Theme.glyph(0xf00e2) // 󰃢
            text: root.confirming === "all" ? I18n.tr("Sure?") : I18n.tr("Clear all · %1", Cleanup.size(root.total))
            accent: Theme.red
            active: true
            onClicked: if (!Cleanup.busy) {
                root.ask("all", () => Cleanup.clean(root.ready.map(item => item.id)));
            }
        }
    }
}
