import QtQuick
import QtQuick.Layouts

// One tile of the system menu's grid: a glyph in a circle, a name and its
// state under it, all of the same size. A tile that is on is tinted with its
// accent. A click emits toggled(); with `expandable` only the circle does, and
// a click elsewhere emits clicked(), e.g. to show details. Bigger in touch
// mode.
Rectangle {
    id: root

    property int glyph
    property string title
    property string detail
    property string note // short, next to the name, e.g. a battery's charge
    property bool checked: false
    property bool available: true // whether it can be switched
    property bool expandable: false
    property bool expanded: false
    property color accent: Theme.lavender

    readonly property int padding: 8
    readonly property bool hovered: tileMouse.containsMouse || circleMouse.containsMouse

    signal toggled
    signal clicked

    Layout.fillWidth: true
    // The same width for every tile, whatever its text
    Layout.preferredWidth: 1
    implicitHeight: Modes.touch ? 52 : 44
    radius: 10
    opacity: available ? 1 : 0.5
    color: {
        if (checked) {
            return Theme.alpha(accent, hovered ? 0.3 : 0.18);
        }
        if (hovered) {
            return Theme.surface1;
        }
        return Theme.surface0;
    }

    Behavior on color {
        ColorAnimation {
            duration: 150
        }
    }

    MouseArea {
        id: tileMouse
        anchors.fill: parent
        hoverEnabled: true
        enabled: root.available || root.expandable
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            if (root.expandable) {
                root.clicked();
            } else {
                root.toggled();
            }
        }
    }

    Rectangle {
        id: circle

        anchors.left: parent.left
        anchors.leftMargin: root.padding
        anchors.verticalCenter: parent.verticalCenter
        width: 28
        height: width
        radius: width / 2
        color: {
            if (root.checked) {
                return root.accent;
            }
            if (circleMouse.containsMouse) {
                return Theme.surface2;
            }
            return Theme.alpha(Theme.overlay1, 0.25);
        }

        Label {
            anchors.centerIn: parent
            text: Theme.glyph(root.glyph)
            font.pixelSize: 14
            color: root.checked ? Theme.base : Theme.subtext0
        }
    }

    // The tile's whole left end, easier to hit than the circle alone
    MouseArea {
        id: circleMouse
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: circle.width + 2 * root.padding
        visible: root.expandable && root.available
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.toggled()
    }

    ColumnLayout {
        anchors.left: circle.right
        anchors.right: parent.right
        anchors.leftMargin: root.padding
        anchors.rightMargin: root.padding
        anchors.verticalCenter: parent.verticalCenter
        spacing: 0

        RowLayout {
            Layout.fillWidth: true
            spacing: 4

            Label {
                Layout.fillWidth: true
                text: root.title
                font.bold: true
            }
            Label {
                visible: root.note !== ""
                text: root.note
                font.pixelSize: 11
                color: Theme.subtext0
            }
            Label {
                visible: root.expandable
                text: Theme.glyph(root.expanded ? 0xf0143 : 0xf0140) // 󰅃 / 󰅀
                color: Theme.overlay1
            }
        }
        Label {
            Layout.fillWidth: true
            text: root.detail
            font.pixelSize: 11
            color: Theme.subtext0
        }
    }
}
