pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// What can go from the disk (cleanup.py), for the cleanup menu. Here and not
// in the menu, so a cleanup that takes minutes goes on after it closes.
Singleton {
    id: root

    property var items: [] // [{ id, title, detail, bytes, blocked, contents? }]
    property real free: 0 // bytes
    property bool scanned: false
    property string error: ""
    property var queue: [] // ids still to clean
    property var confirmed: ({}) // id → the names of its contents the menu showed
    property string cleaning: "" // id
    property bool scanAgain: false // the running scan is from before a cleanup
    // Not cleaner.running: a binding to it still says true in onExited
    readonly property bool busy: cleaning !== ""
    // A scan takes half a minute; until then the items are the last scan's
    readonly property bool scanning: scanner.running

    function size(bytes) {
        const gib = 1073741824;
        if (bytes >= 10 * gib) {
            return `${Math.round(bytes / gib)} GB`;
        }
        return bytes >= gib ? `${(bytes / gib).toFixed(1)} GB` : `${Math.round(bytes / 1048576)} MB`;
    }

    function refresh() {
        if (!busy) {
            scanner.running = true;
        }
    }

    // confirmed: for an item with contents, the names that were listed;
    // cleanup.py removes nothing else
    function clean(ids, confirmed) {
        if (busy) {
            return;
        }
        error = "";
        queue = ids;
        root.confirmed = confirmed ?? {};
        next();
    }

    function next() {
        if (!queue.length) {
            cleaning = "";
            if (scanner.running) {
                scanAgain = true;
            } else {
                scanner.running = true;
            }
            return;
        }
        cleaning = queue[0];
        queue = queue.slice(1);
        cleaner.command = [Quickshell.shellPath("cleanup.py"), "clean", cleaning, ...(confirmed[cleaning] ?? [])];
        cleaner.running = true;
    }

    Process {
        id: scanner

        command: [Quickshell.shellPath("cleanup.py"), "scan"]
        onExited: {
            if (root.scanAgain) {
                root.scanAgain = false;
                Qt.callLater(root.refresh);
            }
        }
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const r = JSON.parse(text);
                    root.items = r.items;
                    root.free = r.free;
                    root.scanned = true;
                } catch (e) {
                    root.error = I18n.tr("Couldn't look at the disk");
                }
            }
        }
    }

    Process {
        id: cleaner

        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    if (JSON.parse(text).error) {
                        root.error = JSON.parse(text).error;
                    }
                } catch (e) {
                    root.error = I18n.tr("The cleanup failed");
                }
            }
        }
        onExited: Qt.callLater(root.next)
    }
}
