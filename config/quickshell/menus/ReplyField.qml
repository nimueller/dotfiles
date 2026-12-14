import QtQuick
import QtQuick.Layouts

// A reply typed right into a notification (an inline reply, which chat
// apps offer): Enter or the arrow sends it, Escape cancels.
RowLayout {
    id: root

    property string placeholder: ""
    property color accent: Theme.lavender

    signal sent(string text)
    signal cancelled

    function focusField() {
        field.focusField();
    }

    function send() {
        const text = field.text.trim();
        if (text === "") {
            return;
        }
        sent(text);
    }

    spacing: 6

    InputField {
        id: field

        Layout.fillWidth: true
        accent: root.accent
        placeholder: root.placeholder !== "" ? root.placeholder : I18n.tr("Reply…")
        onAccepted: root.send()
        onKeyPressed: event => {
            if (event.key === Qt.Key_Escape) {
                event.accepted = true;
                root.cancelled();
            }
        }
    }
    IconButton {
        glyph: Theme.glyph(0xf048a) // 󰒊
        accent: root.accent
        active: field.text.trim() !== ""
        onClicked: root.send()
    }
}
