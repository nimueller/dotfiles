pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Waiting updates from pacman, the AUR and Flatpak, and the age of the
// dotfiles' flake.lock (updates.py), for the bar's update chip and the
// system menu. The chip shows only `critical` updates: some fix a security
// issue, Arch has news since the last full upgrade (then it's red and opens
// them first, updates.qml), or that upgrade is weeks old. Checked a minute after the start and then every hour; the
// system menu asks again when it opens (refresh()), and so does the
// terminal of the update when it closes.
Singleton {
    id: root

    property var pacman: null // counts, null while unknown or without the tool
    property var aur: null
    property var flatpak: null
    property string aurHelper: "" // yay or paru, "" without one
    property var flakeAge: null // days
    property bool flakeStale: false
    property var security: [] // [{ package, issue, severity }]
    property var news: [] // [{ title, link, date }], since the last full upgrade
    property var lastUpgrade: null // days
    property bool upgradeStale: false
    property bool checked: false // at least once
    readonly property bool checking: helper.running

    readonly property int total: (pacman ?? 0) + (aur ?? 0) + (flatpak ?? 0)
    readonly property bool critical: total > 0 && (security.length > 0 || news.length > 0 || upgradeStale)

    function refresh() {
        helper.running = true;
    }

    // pacman and the AUR together through the helper, then Flatpak; in a
    // terminal that stays open to read, ending with whether to reboot
    // (reboot-check). It checks again when the update is
    // through (ipc.sh, the chip goes away at once) and once it's closed.
    // Unattended after the sudo password: no menus or questions, which take
    // their default answer (a conflict aborts, then `upgrade` asks), and
    // sudo kept alive (--sudoloop) so installing the AUR builds doesn't ask
    // again. Most packages are already in the cache (download-updates.sh).
    // When the system part fails (a conflict, an unmet dependency), the rest
    // still runs, and the last line says so in red: above it, reboot-check's
    // green "No reboot needed" would read as a successful update.
    function update() {
        const system = aurHelper ? `${aurHelper} -Syu --noconfirm --sudoloop --removemake` : "sudo pacman -Syu --noconfirm";
        const flatpak = "flatpak update -y --noninteractive";
        const done = `'${Quickshell.shellPath("ipc.sh")}' updates refresh`;
        const failed = "printf '\\033[1;31m%s\\033[0m\\n' 'The system update failed, see above. Fix it, then run upgrade.'";
        const script = `${system} || system_failed=1; ${flatpak}; reboot-check; ${done}; if [ -n "$system_failed" ]; then ${failed}; fi`;
        updater.command = ["kitty", "--hold", "sh", "-c", script];
        updater.running = true;
    }

    IpcHandler {
        target: "updates"

        function refresh(): void {
            root.refresh();
        }
    }

    Process {
        id: helper

        command: [Quickshell.shellPath("updates.py")]
        stdout: StdioCollector {
            onStreamFinished: {
                let r;
                try {
                    r = JSON.parse(text);
                } catch (e) {
                    return;
                }
                root.pacman = r.pacman;
                root.aur = r.aur;
                root.flatpak = r.flatpak;
                root.aurHelper = r.aurHelper ?? "";
                root.flakeAge = r.flakeAge;
                root.flakeStale = !!r.flakeStale;
                root.security = r.security ?? [];
                root.news = r.news ?? [];
                root.lastUpgrade = r.lastUpgrade ?? null;
                root.upgradeStale = !!r.upgradeStale;
                root.checked = true;
            }
        }
    }

    Process {
        id: updater
        onExited: root.refresh()
    }

    // Not right at login, when the network may not be up yet
    Timer {
        interval: 60000
        running: true
        onTriggered: {
            root.refresh();
            interval = 3600000;
            repeat = true;
            restart();
        }
    }
}
