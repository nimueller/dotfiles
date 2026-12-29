import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland

// Card above the right end of the bar (its centre for the clock, its left end
// for the system menu), shared
// by the bar menus. Closes on Escape or a click outside; `toggle.sh <name>`
// opens and closes it. Menus are created when they open and destroyed on
// close (Menus.qml), unless `resident` (the launcher, the clipboard, the
// notification center): then they only hide, and toggle() shows them again.
PanelWindow {
    id: root

    required property string name
    property int cardWidth: 380
    property bool centered: false
    property bool atLeft: false
    property bool resident: false
    property bool shown: !resident
    property real closedAt: 0
    default property alias content: body.data

    function close() {
        if (resident) {
            shown = false;
            closedAt = Date.now();
            return;
        }
        // Let go of the keyboard focus and the window before it's destroyed:
        // tearing down a still focused item crashed in Qt's input method now
        // and then (QInputMethod::commit while the items were deleted)
        card.focus = false;
        shown = false;
        Menus.close(name);
    }

    // Resident menus: a click on the bar icon first closes the menu through
    // the focus grab, so ignore the toggle that follows right after
    function toggle() {
        if (shown) {
            close();
        } else if (!Menus.justClosed(closedAt)) {
            shown = true;
        }
    }

    onShownChanged: {
        if (shown) {
            card.opacity = 0;
            slide.y = 12;
            intro.restart();
        }
    }

    visible: shown

    anchors {
        bottom: true
        right: !centered && !atLeft
        left: atLeft
    }
    margins {
        bottom: 6
        right: centered || atLeft ? 0 : 6
        left: atLeft ? 6 : 0
    }

    // What fits on the screen above the bar. A card that needs more scrolls.
    readonly property real room: (screen?.height ?? 0) - 60

    // Bigger in tablet mode, for fingers: the card at its usual size, scaled
    // up, so the menus need no sizes of their own for it. As far as the
    // screen's height allows, above the bar.
    readonly property real zoom: {
        if (!Modes.tablet) {
            return 1;
        }
        return Math.max(1, Math.min(1.3, room / card.implicitHeight));
    }

    implicitWidth: Math.ceil(cardWidth * zoom)
    implicitHeight: Math.ceil(card.implicitHeight * zoom)
    color: "transparent"
    exclusiveZone: 0

    WlrLayershell.namespace: `quickshell-${name}`
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

    HyprlandFocusGrab {
        active: root.shown
        windows: [root]
        onCleared: root.close()
    }

    Rectangle {
        id: card

        readonly property int margin: 16

        width: root.cardWidth
        implicitHeight: Math.min(body.implicitHeight + 2 * margin, root.room)
        scale: root.zoom
        transformOrigin: Item.TopLeft
        radius: 12
        color: Theme.base
        border.width: 1
        border.color: Theme.surface0

        focus: true
        Keys.onEscapePressed: root.close()

        // Slide up out of the bar
        opacity: 0
        transform: Translate {
            id: slide
            y: 12
        }
        Component.onCompleted: intro.start()
        ParallelAnimation {
            id: intro
            NumberAnimation {
                target: card
                property: "opacity"
                to: 1
                duration: 160
                easing.type: Easing.OutCubic
            }
            NumberAnimation {
                target: slide
                property: "y"
                to: 0
                duration: 200
                easing.type: Easing.OutCubic
            }
        }

        Flickable {
            id: scroller

            readonly property bool overflows: contentHeight > height

            anchors.fill: parent
            anchors.margins: 1 // the card's border
            contentHeight: body.implicitHeight + 2 * body.y
            boundsBehavior: Flickable.StopAtBounds
            interactive: overflows
            clip: overflows

            ColumnLayout {
                id: body

                x: card.margin - scroller.anchors.margins
                y: x
                width: scroller.width - 2 * x
                spacing: 16
            }
        }

        // Where it's scrolled to, in the card's margin
        Rectangle {
            visible: scroller.overflows
            anchors.right: parent.right
            anchors.rightMargin: 5
            y: scroller.y + scroller.visibleArea.yPosition * scroller.height
            width: 4
            height: scroller.visibleArea.heightRatio * scroller.height
            radius: 2
            color: Theme.surface2
        }
    }
}
