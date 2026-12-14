import QtQuick
import Quickshell
import Quickshell.Io

// A copy of an Adwaita symbolic icon in another colour, for notify-send's
// -i. Symbolic icons are drawn in a dark grey that vanishes on the dark
// notification cards, and the daemon renders in software, which can't tint
// them. So a recoloured copy goes to the cache at the start; `icon` is its
// path once it's written, the theme's grey icon until then.
Scope {
    id: root

    // e.g. "status/alarm-symbolic"
    required property string name
    required property color color

    readonly property string sourcePath: `/usr/share/icons/Adwaita/symbolic/${name}.svg`
    // The grey Adwaita draws its symbolic icons in
    readonly property string sourceColor: "#2e3436"
    readonly property string cacheHome: Quickshell.env("XDG_CACHE_HOME") || Quickshell.env("HOME") + "/.cache"
    readonly property string fileName: name.split("/").pop()
    readonly property string tintedPath: `${cacheHome}/quickshell-${fileName}-${color.toString().slice(1)}.svg`

    property string icon: fileName

    FileView {
        path: root.sourcePath
        printErrors: false
        onLoaded: tinted.setText(text().split(root.sourceColor).join(root.color.toString()))
    }

    FileView {
        id: tinted

        path: root.tintedPath
        printErrors: false
        onSaved: root.icon = root.tintedPath
    }
}
