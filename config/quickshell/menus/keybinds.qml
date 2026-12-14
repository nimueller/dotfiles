// Software rendering: as fast to open, a fraction of the memory (see daemon.qml)
//@ pragma Env QT_QUICK_BACKEND=software
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io

// The keyboard shortcuts (SUPER + /, keybinds.lua), by category: the binds
// that have a description ("Category: what it does"), read from
// `hyprctl binds -j`, so the list is always the one Hyprland uses. Binds with
// the same description share a line. Type to search the descriptions and
// keys; Escape closes.
Popup {
    id: root

    name: "keybinds"
    centered: true
    cardWidth: 620

    readonly property int listHeight: 460
    // Hyprland's modifier bits, in the order they're written
    readonly property var modifiers: [
        {
            bit: 64,
            name: "SUPER"
        },
        {
            bit: 4,
            name: "CTRL"
        },
        {
            bit: 8,
            name: "ALT"
        },
        {
            bit: 1,
            name: "SHIFT"
        }
    ]
    // Key names as they're printed on the keys
    readonly property var keyNames: ({
            mouse_down: I18n.tr("Wheel down"),
            mouse_up: I18n.tr("Wheel up"),
            "mouse:272": I18n.tr("Left button"),
            "mouse:273": I18n.tr("Right button"),
            up: "↑",
            down: "↓",
            left: "←",
            right: "→",
            semicolon: ";",
            bracketleft: "[",
            apostrophe: "'",
            minus: "-",
            slash: "/",
            equal: "=",
            Escape: "Esc",
            XF86AudioPlay: I18n.tr("Play"),
            XF86AudioPause: I18n.tr("Pause"),
            XF86AudioNext: I18n.tr("Next"),
            XF86AudioPrev: I18n.tr("Previous"),
            XF86AudioStop: I18n.tr("Stop"),
            XF86AudioMute: I18n.tr("Mute"),
            XF86AudioMicMute: I18n.tr("Microphone mute"),
            XF86AudioRaiseVolume: I18n.tr("Volume up"),
            XF86AudioLowerVolume: I18n.tr("Volume down"),
            XF86MonBrightnessUp: I18n.tr("Brightness up"),
            XF86MonBrightnessDown: I18n.tr("Brightness down"),
            XF86Calculator: I18n.tr("Calculator"),
            XF86PowerOff: I18n.tr("Power button")
        })
    // More keys than this with the same modifiers show as "first … last"
    readonly property int listedKeys: 4

    // [{ category, text, keys }], in the order of keybinds.lua
    property var shortcuts: []
    property string query: ""

    readonly property var shown: {
        const words = query.trim().toLowerCase().split(/\s+/).filter(word => word !== "");
        return shortcuts.filter(shortcut => {
            const haystack = `${shortcut.category} ${shortcut.text} ${shortcut.keys}`.toLowerCase();
            return words.every(word => haystack.includes(word));
        });
    }

    // The shown shortcuts with a heading row before each category:
    // [{ heading }, { text, keys }, …]
    readonly property var rows: {
        const result = [];
        let category = null;
        for (const shortcut of shown) {
            if (shortcut.category !== category) {
                category = shortcut.category;
                result.push({
                    heading: category
                });
            }
            result.push(shortcut);
        }
        return result;
    }

    // "SUPER + SHIFT + Q"
    function combination(bind) {
        const names = modifiers.filter(modifier => (bind.modmask & modifier.bit) !== 0).map(modifier => modifier.name);
        return names.concat([keyName(bind.key)]).join(" + ");
    }

    function keyName(key) {
        if (Object.prototype.hasOwnProperty.call(keyNames, key)) {
            return keyNames[key];
        }
        if (key.length === 1) {
            return key.toUpperCase();
        }
        return key;
    }

    // The binds of one description: per set of modifiers "SUPER + H / L",
    // or "SUPER + 1 … 0" for more than a few keys
    function keysText(binds) {
        const byModifiers = new Map();
        for (const bind of binds) {
            const prefix = combination(Object.assign({}, bind, {
                key: ""
            }));
            const keys = byModifiers.get(prefix) ?? [];
            keys.push(keyName(bind.key));
            byModifiers.set(prefix, keys);
        }
        const groups = [];
        byModifiers.forEach((keys, prefix) => groups.push(prefix + keyList(keys)));
        return groups.join("   ");
    }

    function keyList(keys) {
        if (keys.length > listedKeys) {
            return `${keys[0]} … ${keys[keys.length - 1]}`;
        }
        return keys.join(" / ");
    }

    // hyprctl's binds → one line per description, in their first bind's order
    function shortcutsFrom(binds) {
        const described = binds.filter(bind => bind.has_description);
        const byDescription = new Map();
        for (const bind of described) {
            const same = byDescription.get(bind.description) ?? [];
            same.push(bind);
            byDescription.set(bind.description, same);
        }
        const result = [];
        byDescription.forEach((same, description) => result.push(shortcut(description, same)));
        return result;
    }

    function shortcut(description, binds) {
        const translated = I18n.tr(description);
        const separator = translated.indexOf(": ");
        return {
            category: separator < 0 ? "" : translated.slice(0, separator),
            text: separator < 0 ? translated : translated.slice(separator + 2),
            keys: keysText(binds)
        };
    }

    Process {
        running: true
        command: ["hyprctl", "binds", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    root.shortcuts = root.shortcutsFrom(JSON.parse(text));
                } catch (error) {
                    console.warn("keybinds: hyprctl binds isn't JSON");
                }
            }
        }
    }

    Component.onCompleted: search.focusField()

    Header {
        glyph: Theme.glyph(0xf030c) // 󰌌
        accent: Theme.lavender
        title: I18n.tr("Keyboard shortcuts")
    }

    InputField {
        id: search

        Layout.fillWidth: true
        accent: Theme.lavender
        placeholder: I18n.tr("Search")
        onTyped: root.query = text
    }

    ListView {
        Layout.fillWidth: true
        Layout.preferredHeight: root.listHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        model: root.rows

        delegate: Item {
            id: row

            required property var modelData
            readonly property bool isHeading: modelData.heading !== undefined

            width: ListView.view.width
            height: isHeading ? 32 : 26

            SectionTitle {
                anchors.left: parent.left
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 4
                visible: row.isHeading
                text: row.modelData.heading ?? ""
            }

            RowLayout {
                anchors.fill: parent
                visible: !row.isHeading
                spacing: 12

                Label {
                    Layout.fillWidth: true
                    text: row.modelData.text ?? ""
                }
                Label {
                    text: row.modelData.keys ?? ""
                    font.family: Theme.barFont
                    font.pixelSize: 11
                    color: Theme.lavender
                }
            }
        }
    }
}
