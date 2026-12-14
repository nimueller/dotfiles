import QtQuick
import QtQuick.Layouts
import Quickshell

// Notification center for the bar's bell, part of daemon.qml: the history
// of the notification store, with do not disturb and clear all.
Popup {
    id: popup

    required property var store
    property real now: Date.now()

    name: "notifications"
    // Room for the header in German: title, badge, "Stummschalten" and
    // "Leeren" take 407 px, and at 400 "Leeren" was cut off
    cardWidth: 460
    resident: true

    // The row with how long to silence them is open
    property bool choosingDnd: false

    function silence(until) {
        store.setDnd(true, until);
        choosingDnd = false;
    }

    // "until 14:30", "until tomorrow 07:00", or "" for no end
    function dndEndText() {
        const until = store.dndUntil;
        if (until === 0) {
            return "";
        }
        const end = new Date(until);
        const time = Qt.formatTime(end, "HH:mm");
        const isToday = end.toDateString() === new Date().toDateString();
        if (isToday) {
            return I18n.tr("until %1", time);
        }
        return I18n.tr("until tomorrow %1", time);
    }

    onShownChanged: if (!shown) {
        choosingDnd = false;
    }

    // Keep the ages fresh while open
    Timer {
        interval: 30 * 1000
        running: popup.shown
        repeat: true
        triggeredOnStart: true
        onTriggered: popup.now = Date.now()
    }

    Header {
        glyph: Theme.glyph(popup.store.dnd ? 0xf009b : 0xf009a) // 󰂛 / 󰂚
        accent: popup.store.dnd ? Theme.overlay1 : Theme.lavender
        title: I18n.tr("Notifications")
        badge: popup.store.history.length || ""

        // On: off again. Off: the choice how long, below
        IconButton {
            glyph: Theme.glyph(0xf009b) // 󰂛
            text: popup.store.dnd ? I18n.tr("Silenced") : I18n.tr("Silence")
            accent: Theme.peach
            active: popup.store.dnd || popup.choosingDnd
            onClicked: {
                if (popup.store.dnd) {
                    popup.store.setDnd(false);
                } else {
                    popup.choosingDnd = !popup.choosingDnd;
                }
            }
        }
        IconButton {
            visible: popup.store.history.length > 0
            glyph: Theme.glyph(0xf05e9) // 󰗩
            text: I18n.tr("Clear")
            onClicked: popup.store.clear()
        }
    }

    // How long to silence them
    RowLayout {
        Layout.fillWidth: true
        visible: popup.choosingDnd && !popup.store.dnd
        spacing: 6

        IconButton {
            text: I18n.tr("For an hour")
            accent: Theme.peach
            onClicked: popup.silence(popup.store.hourFromNow())
        }
        IconButton {
            text: I18n.tr("Until tomorrow morning")
            accent: Theme.peach
            onClicked: popup.silence(popup.store.nextMorning())
        }
        IconButton {
            text: I18n.tr("Until I turn it off")
            accent: Theme.peach
            onClicked: popup.silence(0)
        }
    }

    // Do-not-disturb banner
    Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: 32
        visible: popup.store.silenced
        radius: 8
        color: Theme.alpha(Theme.peach, 0.12)

        Label {
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            text: {
                if (!popup.store.dnd) {
                    return I18n.tr("The screen is shared: notifications don't pop up");
                }
                const end = popup.dndEndText();
                if (end !== "") {
                    return I18n.tr("Do not disturb %1: notifications don't pop up", end);
                }
                return I18n.tr("Do not disturb is on: notifications don't pop up");
            }
            font.pixelSize: 11
            color: Theme.peach
        }
    }

    // Empty state
    ColumnLayout {
        Layout.fillWidth: true
        Layout.topMargin: 12
        Layout.bottomMargin: 12
        visible: popup.store.history.length === 0
        spacing: 6

        // Full width with the text centred: with Layout.alignment alone the
        // two sat at the card's left edge (Qt 6.12), centred only on each
        // other
        Label {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            text: Theme.glyph(0xf009c) // 󰂜
            font.pixelSize: 32
            color: Theme.surface2
        }
        Label {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            text: I18n.tr("You're all caught up")
            color: Theme.overlay1
        }
    }

    ListView {
        id: list

        Layout.fillWidth: true
        Layout.preferredHeight: Math.min(contentHeight, 480)
        visible: popup.store.history.length > 0
        clip: true
        spacing: 8
        boundsBehavior: Flickable.StopAtBounds
        // Keys only: a model copies its rows, and a copied entry would keep a
        // dangling pointer to its notification once that is gone
        model: popup.store.history.map(e => e.key)

        delegate: NotificationCard {
            required property int modelData

            width: list.width
            entry: popup.store.entry(modelData) ?? {}
            now: popup.now
            onActivated: {
                popup.store.activate(modelData);
                popup.close();
            }
            onDismissed: popup.store.remove(modelData)
            onReplied: text => popup.store.reply(modelData, text)
        }
    }
}
