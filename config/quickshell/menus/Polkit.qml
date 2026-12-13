import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.Polkit
import Quickshell.Wayland

// The polkit authentication agent (replaces polkit-gnome), part of
// daemon.qml: when pkexec, udisks, NetworkManager & co. need the password,
// a dialog on the focused monitor says what asks for it (for pkexec the
// whole command line), warns about Caps Lock and says when the password was
// wrong. Enter confirms, Escape cancels.
//
// Only one agent per session can register: with another one running
// (polkit-gnome from an old session), this one tells so in a notification.
Scope {
    id: root

    required property var osd

    // pkexec's own action: its message names only the program, not the
    // arguments, so the dialog reads them from pkexec's command line
    readonly property string execAction: "org.freedesktop.policykit.exec"
    // How long the agent gets to register before it counts as taken
    readonly property int registerWait: 5000

    readonly property var flow: agent.flow
    readonly property bool asking: flow?.isResponseRequired ?? false
    readonly property bool wasWrong: flow?.failed ?? false
    // Caps Lock: the OSD's state as the dialog opens, then what the typed
    // keys say. The OSD only learns of the key through Hyprland's bind and
    // `hyprctl devices`, which didn't follow while the dialog had the
    // keyboard; the field sees every key itself.
    property bool capsLock: false
    readonly property string infoText: {
        if (!flow || flow.supplementaryIsError) {
            return "";
        }
        return flow.supplementaryMessage;
    }
    property string command: ""
    // Wrong passwords left before pam_faillock locks the account (lock-lockout
    // tries); -1 while unknown
    property int triesLeft: -1

    function submit() {
        if (!asking) {
            return;
        }
        flow.submit(field.text);
        field.text = "";
    }

    function cancel() {
        flow?.cancelAuthenticationRequest();
    }

    // "4711 pkexec --user root sh -c …" → "sh -c …"
    function commandFrom(pgrepLine) {
        const pidAndPkexec = 2;
        const words = pgrepLine.trim().split(" ").slice(pidAndPkexec);
        let start = 0;
        while (start < words.length && words[start].startsWith("--")) {
            const takesValue = words[start] === "--user";
            start += takesValue ? 2 : 1;
        }
        return words.slice(start).join(" ");
    }

    // A letter in upper case without Shift, or in lower case with it, means
    // Caps Lock is on; the Caps Lock key itself flips it
    function noteCapsLock(event) {
        if (event.key === Qt.Key_CapsLock) {
            capsLock = !capsLock;
            return;
        }
        const letter = event.text;
        const isLetter = letter.length === 1 && letter.toLowerCase() !== letter.toUpperCase();
        if (!isLetter) {
            return;
        }
        const isUpper = letter === letter.toUpperCase();
        const isShifted = (event.modifiers & Qt.ShiftModifier) !== 0;
        capsLock = isUpper !== isShifted;
    }

    function wrongPasswordText() {
        if (triesLeft === 1) {
            return I18n.tr("Wrong password. One more wrong one locks the account for a while.");
        }
        if (triesLeft > 1) {
            return I18n.tr("Wrong password, %1 tries left.", triesLeft);
        }
        return I18n.tr("Wrong password, try again.");
    }

    function errorText() {
        if (flow?.supplementaryIsError && flow.supplementaryMessage !== "") {
            return flow.supplementaryMessage;
        }
        if (wasWrong && asking) {
            return wrongPasswordText();
        }
        return "";
    }

    PolkitAgent {
        id: agent

        onAuthenticationRequestStarted: {
            root.command = "";
            root.capsLock = root.osd.locks.caps;
            root.osd.refreshLocks();
            root.triesLeft = -1;
            tries.running = true;
            if (root.flow?.actionId === root.execAction) {
                pkexecLine.running = true;
            }
        }
    }

    // The state read as the dialog opened
    Connections {
        target: root.osd

        function onLocksChanged() {
            root.capsLock = root.osd.locks.caps;
        }
    }

    // Count again after each wrong password
    Connections {
        target: root.flow

        function onAuthenticationFailed() {
            tries.running = true;
        }
    }

    Process {
        id: tries

        command: ["lock-lockout", "tries"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    root.triesLeft = JSON.parse(text).triesLeft;
                } catch (error) {
                    console.warn("polkit: lock-lockout tries isn't JSON");
                }
            }
        }
    }

    // The newest pkexec of this user: the one waiting for this dialog
    Process {
        id: pkexecLine

        command: ["pgrep", "--list-full", "--newest", "--exact", "--uid", Quickshell.env("USER") ?? "", "pkexec"]
        stdout: StdioCollector {
            onStreamFinished: root.command = root.commandFrom(text)
        }
    }

    Timer {
        running: true
        interval: root.registerWait
        onTriggered: if (!agent.isRegistered) {
            Quickshell.execDetached(["notify-send", "-a", "System", "-u", "critical", I18n.tr("Password prompts unavailable"), I18n.tr("Another polkit agent is running, so the shell's can't register. Stop it and restart the shell.")]);
        }
    }

    // A new prompt, also after a wrong password: an empty field, focused
    // once the window is shown
    onAskingChanged: if (asking) {
        field.text = "";
        Qt.callLater(field.focusField);
    }

    PanelWindow {
        id: window

        screen: Quickshell.screens.find(s => s.name === Hyprland.focusedMonitor?.name) ?? Quickshell.screens[0]
        visible: agent.isActive
        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"

        WlrLayershell.namespace: "quickshell-polkit"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

        Rectangle {
            anchors.fill: parent
            color: Theme.alpha(Theme.crust, 0.8)

            Rectangle {
                id: card

                anchors.centerIn: parent
                width: 420
                implicitHeight: column.implicitHeight + 40
                radius: 12
                color: Theme.base
                border.width: 1
                border.color: Theme.surface0

                focus: true
                Keys.onEscapePressed: root.cancel()

                ColumnLayout {
                    id: column

                    anchors {
                        left: parent.left
                        right: parent.right
                        top: parent.top
                        margins: 20
                    }
                    spacing: 14

                    Header {
                        glyph: Theme.glyph(0xf033e) // 󰌾
                        accent: Theme.lavender
                        title: I18n.tr("Authentication required")
                    }

                    Label {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        elide: Text.ElideNone
                        text: root.flow?.message ?? ""
                    }

                    // What runs as root, for pkexec
                    Rectangle {
                        Layout.fillWidth: true
                        visible: root.command !== ""
                        implicitHeight: commandLabel.implicitHeight + 16
                        radius: 8
                        color: Theme.mantle

                        Text {
                            id: commandLabel

                            anchors {
                                left: parent.left
                                right: parent.right
                                verticalCenter: parent.verticalCenter
                                margins: 10
                            }
                            text: root.command
                            wrapMode: Text.WrapAnywhere
                            color: Theme.peach
                            font.family: Theme.barFont
                            font.pixelSize: 12
                        }
                    }

                    Label {
                        Layout.fillWidth: true
                        text: `${Theme.glyph(0xf0004)}  ${root.flow?.selectedIdentity?.displayName ?? ""}` // 󰀄
                        color: Theme.subtext0
                    }

                    InputField {
                        id: field

                        Layout.fillWidth: true
                        masked: !(root.flow?.responseVisible ?? false)
                        accent: Theme.lavender
                        placeholder: root.asking ? I18n.tr("Password") : I18n.tr("Checking…")
                        onAccepted: root.submit()
                        onKeyPressed: event => root.noteCapsLock(event)
                    }

                    Label {
                        Layout.fillWidth: true
                        visible: root.capsLock
                        text: `${Theme.glyph(0xf0632)}  ${I18n.tr("Caps Lock is on")}` // 󰘲
                        color: Theme.peach
                    }

                    Label {
                        Layout.fillWidth: true
                        visible: text !== ""
                        wrapMode: Text.WordWrap
                        elide: Text.ElideNone
                        text: root.errorText()
                        color: Theme.red
                    }

                    Label {
                        Layout.fillWidth: true
                        visible: text !== ""
                        wrapMode: Text.WordWrap
                        elide: Text.ElideNone
                        text: root.infoText
                        color: Theme.subtext0
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Item {
                            Layout.fillWidth: true
                        }
                        IconButton {
                            text: I18n.tr("Cancel")
                            onClicked: root.cancel()
                        }
                        IconButton {
                            glyph: Theme.glyph(0xf012c) // 󰄬
                            text: I18n.tr("Authenticate")
                            accent: Theme.green
                            active: root.asking && field.text !== ""
                            onClicked: root.submit()
                        }
                    }
                }
            }
        }
    }
}
