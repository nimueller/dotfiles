import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland

// One choice in the screen-sharing picker (SharePicker.qml): a picture of
// the monitor or window, taken once as the picker opens, with its name below.
Rectangle {
    id: tile

    // A ShellScreen or a toplevel's wayland handle; null shows only the icon
    property var source: null
    property string icon: ""
    property string title: ""
    property string detail: ""
    property bool selected: false
    // Set by the picker, so the tiles of a row fill its width
    property real tileWidth: 256

    readonly property real padding: 8
    readonly property size pictureSize: {
        const width = tileWidth - 2 * padding;
        return Qt.size(width, Math.round(width * 9 / 16));
    }

    signal clicked
    signal doubleClicked

    implicitWidth: tileWidth
    implicitHeight: column.implicitHeight + 2 * padding
    radius: 10
    color: {
        if (selected) {
            return Theme.alpha(Theme.mauve, 0.18);
        }
        if (mouse.containsMouse) {
            return Theme.surface0;
        }
        return "transparent";
    }
    border.width: selected ? 2 : 0
    border.color: Theme.mauve

    ColumnLayout {
        id: column

        anchors {
            left: parent.left
            right: parent.right
            top: parent.top
            margins: tile.padding
        }
        spacing: 6

        Rectangle {
            Layout.preferredWidth: tile.pictureSize.width
            Layout.preferredHeight: tile.pictureSize.height
            radius: 6
            color: Theme.mantle

            ScreencopyView {
                id: picture

                anchors.centerIn: parent
                width: implicitWidth
                height: implicitHeight
                constraintSize: tile.pictureSize
                captureSource: tile.source
                live: false
            }

            // Until the picture is there, or for a window without one
            Image {
                anchors.centerIn: parent
                width: 48
                height: 48
                visible: !picture.hasContent && status === Image.Ready
                source: tile.icon !== "" ? Quickshell.iconPath(tile.icon, true) : ""
                sourceSize: Qt.size(96, 96)
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            Image {
                Layout.preferredWidth: 16
                Layout.preferredHeight: 16
                visible: status === Image.Ready
                source: tile.icon !== "" ? Quickshell.iconPath(tile.icon, true) : ""
                sourceSize: Qt.size(32, 32)
            }
            Label {
                Layout.fillWidth: true
                text: tile.title
                font.bold: tile.selected
                color: tile.selected ? Theme.mauve : Theme.text
            }
        }

        Label {
            Layout.fillWidth: true
            visible: tile.detail !== ""
            text: tile.detail
            font.pixelSize: 10
            color: Theme.overlay1
        }
    }

    MouseArea {
        id: mouse

        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: tile.clicked()
        onDoubleClicked: tile.doubleClicked()
    }
}
