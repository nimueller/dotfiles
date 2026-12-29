import QtQuick
import QtQuick.Layouts

// Menu title row: glyph, title, then the menu's own buttons on the right.
// With `expandable` a click on the title emits clicked(), to show more.
RowLayout {
    id: root

    property string glyph: ""
    property color accent: Theme.blue
    property string title: ""
    property string badge: ""
    property color badgeColor: accent
    property bool expandable: false
    property bool expanded: false
    default property alias actions: actionRow.data

    signal clicked

    Layout.fillWidth: true
    spacing: 8

    Label {
        text: root.glyph
        color: root.accent
        font.pixelSize: 16
    }
    Label {
        text: root.title
        font.pixelSize: 14
        font.bold: true

        // Reaches over the glyph on its left and the arrow on its right
        MouseArea {
            anchors.fill: parent
            anchors.margins: -10
            anchors.leftMargin: -28
            anchors.rightMargin: -28
            visible: root.expandable
            cursorShape: Qt.PointingHandCursor
            onClicked: root.clicked()
        }
    }
    Label {
        visible: root.expandable
        text: Theme.glyph(root.expanded ? 0xf0143 : 0xf0140) // 󰅃 / 󰅀
        color: Theme.overlay1
    }
    Rectangle {
        visible: !!root.badge
        implicitWidth: badgeLabel.implicitWidth + 12
        implicitHeight: 18
        radius: 9
        color: Theme.alpha(root.badgeColor, 0.18)

        Label {
            id: badgeLabel
            anchors.centerIn: parent
            text: root.badge
            font.pixelSize: 10
            font.bold: true
            color: root.badgeColor
        }
    }
    Item {
        Layout.fillWidth: true
    }
    RowLayout {
        id: actionRow
        spacing: 6
    }
}
