import QtQuick
import Quickshell
import Quickshell.Io

// Copies of Adwaita's symbolic icons in another colour, for the notification
// cards (NotificationStore.qml). The full-colour device icons Adwaita still
// has ("phone", "drive-removable-media") look dated next to the shell's
// flat glyphs, and the symbolic ones are drawn in a dark grey that vanishes
// on the dark cards; the daemon renders in software, which can't tint them.
// So a recoloured copy goes to the cache and the card shows that file.
Scope {
    id: root

    readonly property string themePath: "/usr/share/icons/Adwaita/symbolic"
    // The folders of themePath, the likeliest for notifications first
    readonly property var categories: ["devices", "status", "actions", "mimetypes", "places", "categories", "emotes", "legacy", "ui"]
    // The greys and the black Adwaita draws its symbolic icons in; the
    // green, red and orange of a status stay
    readonly property var sourceColors: /#(2e3436|2e3434|474747|bebebe|222222|222|000000|000)\b/gi
    readonly property string symbolicSuffix: "-symbolic"
    readonly property string cacheHome: Quickshell.env("XDG_CACHE_HOME") || Quickshell.env("HOME") + "/.cache"
    // Icon name (without the suffix) → its symbolic SVG, "" when there is none;
    // looked up once per name
    property var sources: ({})

    // file:// URL of the symbolic version of the icon in that colour, or ""
    // when Adwaita has none (an app's own icon, say). Name with or without
    // "-symbolic". Synchronous, so a notification has its icon right away.
    function tinted(name, color) {
        // A name, not a path into another folder
        if (name.includes("/")) {
            return "";
        }
        const base = name.endsWith(symbolicSuffix) ? name.slice(0, -symbolicSuffix.length) : name;
        if (!(base in sources)) {
            sources[base] = find(base);
        }
        const source = sources[base];
        if (!source) {
            return "";
        }
        const colorName = color.toString();
        const fileName = source.split("/").pop().replace(/\.svg$/, "");
        const target = `${cacheHome}/quickshell-${fileName}-${colorName.slice(1)}.svg`;
        reader.path = source;
        writer.path = target;
        writer.setText(recolor(reader.text(), colorName));
        return `file://${target}`;
    }

    // Paths without a fill of their own draw in black: they get it from
    // the root element
    function recolor(svg, colorName) {
        return svg.replace(sourceColors, colorName).replace("<svg", `<svg fill="${colorName}"`);
    }

    // Like the icon theme spec, a name Adwaita doesn't have falls back to a
    // shorter one: "drive-removable-media-usb" to "drive-removable-media".
    // Not down to a single word, where "audio" or "video" would stand in
    // for an app's own icon.
    function find(base) {
        for (let name = base; name !== ""; name = shorter(name)) {
            const path = findExact(name);
            if (path) {
                return path;
            }
        }
        return "";
    }

    function shorter(name) {
        const dash = name.lastIndexOf("-");
        if (dash < 0 || !name.slice(0, dash).includes("-")) {
            return "";
        }
        return name.slice(0, dash);
    }

    function findExact(name) {
        for (const category of categories) {
            const path = `${themePath}/${category}/${name}${symbolicSuffix}.svg`;
            reader.path = path;
            if (reader.text() !== "") {
                return path;
            }
        }
        return "";
    }

    FileView {
        id: reader

        blockAllReads: true
        printErrors: false
    }

    FileView {
        id: writer

        blockWrites: true
    }
}
