// Software rendering: as fast to open, a fraction of the memory (see daemon.qml)
//@ pragma Env QT_QUICK_BACKEND=software
import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Io

// System menu for the bar's distro logo: the updates and what needs
// attention, with a click on the title the whole system at a glance (host,
// kernel, the monitors' resolutions, uptime, packages, waiting updates of
// pacman, the AUR and Flatpak, the last upgrade, security fixes and Arch
// news among them, and the age of flake.lock) and the live use of CPU,
// memory, swap, the disks (/ and the home folder's, if that's another
// partition) and GPU, read every 2 seconds while it's open, and the
// brightness of the screens (the backlight, or monitors over DDC/CI), tiles
// (QuickTile.qml) to keep the screen awake (Awake.qml) and for the night light (hyprsunset,
// scheduled by night-light.py; a click on it shows when it's on). The gear
// opens Machine Settings. Also
// Bluetooth, the on-screen keyboard and power, which a compact bar
// (Modes.compactBar) leaves out.
Popup {
    id: root

    name: "system"
    atLeft: true
    cardWidth: 400

    property var info: ({}) // os, kernel, host, cores, packages, uptime (s)
    property var monitors: [] // hyprctl monitors: name, model, width, height, refreshRate, scale
    property real cpu: 0 // 0..1
    property var cpuTemp: null // °C
    property var lastCpu: null // [busy, total] of the previous reading
    property var mem: ({
            used: 0,
            total: 1
        })
    property var swap: ({
            used: 0,
            total: 0
        })
    property var disks: [] // { target, used, total }
    property var gpu: null // { name, load, memUsed, memTotal, temp }
    property var backlight: null // { percent } of the built-in screen (backlight.py), null without one
    property var nightLight: null // { on } from hyprsunset, null while it isn't running
    property string nightProblem: "" // why there's no night light: "missing" or "stopped"
    property var nightTimes: null // { night, schedule, from, until, place, temperature } from night-light.py
    readonly property int nightTemperature: nightTimes?.temperature ?? LocalSettings.nightLight.temperature
    property bool infoOpen: false // the whole info list shown
    property bool nightOpen: false // the night light's schedule shown

    readonly property var adapter: Bluetooth.defaultAdapter
    property bool bluetoothHardware: false

    function open(menu) {
        Menus.toggle(menu);
        close();
    }

    // Machine Settings on one of its pages
    function openSettings(page) {
        Menus.settingsPage = page;
        open("settings");
    }

    // Why the night light can't be switched, short for its tile
    function nightProblemText() {
        if (nightProblem === "missing") {
            return I18n.tr("Not installed");
        }
        if (nightProblem === "stopped") {
            return I18n.tr("Not running");
        }
        return I18n.tr("Checking…");
    }

    // The same with what to do about it, "" while the night light works
    function nightProblemHelp() {
        if (nightProblem === "missing") {
            return I18n.tr("The night light needs hyprsunset, which isn't installed. Install the package hyprsunset, then start it with: systemctl --user enable --now hyprsunset");
        }
        if (nightProblem === "stopped") {
            return I18n.tr("The night light needs hyprsunset, which isn't running. Start it, now and at every login, with: systemctl --user enable --now hyprsunset");
        }
        return "";
    }

    // "8 cores · 54 °C"
    function cpuText() {
        const parts = [];
        if (info.cores) {
            parts.push(I18n.tr("%1 cores", info.cores));
        }
        if (cpuTemp !== null) {
            parts.push(`${cpuTemp} °C`);
        }
        return parts.join(" · ");
    }

    function gib(bytes) {
        return `${(bytes / 1073741824).toFixed(1)} GiB`;
    }

    function uptime(s) {
        const d = Math.floor(s / 86400), h = Math.floor(s % 86400 / 3600), m = Math.floor(s % 3600 / 60);
        return `${d ? `${d} d ` : ""}${h ? `${h} h ` : ""}${m} min`;
    }

    // Once: what doesn't change while the menu is open
    Process {
        running: true
        command: ["sh", "-c", '. /etc/os-release; echo "os=$PRETTY_NAME"; echo "kernel=$(uname -r)"; echo "host=$(cat /etc/hostname 2>/dev/null || uname -n)"; echo "cores=$(nproc)"; echo "packages=$(pacman -Qq 2>/dev/null | wc -l)"; echo "uptime=$(cut -d. -f1 /proc/uptime)"']
        stdout: StdioCollector {
            onStreamFinished: {
                const info = {};
                for (const line of text.trim().split("\n")) {
                    const i = line.indexOf("=");
                    info[line.slice(0, i)] = line.slice(i + 1);
                }
                root.info = info;
            }
        }
    }

    Process {
        running: true
        command: ["hyprctl", "-j", "monitors"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    root.monitors = JSON.parse(text);
                } catch (e) {}
            }
        }
    }

    // Waiting updates (Updates.qml): fresh ones while the menu is open
    Component.onCompleted: Updates.refresh()

    function daysAgo(days) {
        return I18n.tr(days === 1 ? "%1 day ago" : "%1 days ago", days);
    }

    // "1920 × 1080 · 60 Hz · scale 1.25", with the model first
    function monitorText(m) {
        const scale = m.scale !== 1 ? I18n.tr("scale %1", m.scale) : "";
        const parts = [m.model, `${m.width} × ${m.height}`, `${Math.round(m.refreshRate)} Hz`, scale];
        return parts.filter(s => s).join(" · ");
    }

    function lastUpgradeText() {
        if (Updates.lastUpgrade === 0) {
            return I18n.tr("Today");
        }
        return daysAgo(Updates.lastUpgrade);
    }

    function newsText() {
        if (Updates.news.length === 1) {
            return Updates.news[0].title;
        }
        return I18n.tr("%1 since the last upgrade", Updates.news.length);
    }

    function flakeText() {
        if (Updates.flakeAge === 0) {
            return I18n.tr("Updated today");
        }
        const hint = Updates.flakeStale ? I18n.tr(" · git pull, then switch") : "";
        return I18n.tr(Updates.flakeAge === 1 ? "%1 day old" : "%1 days old", Updates.flakeAge) + hint;
    }

    // The rows of the info list, [id, label, value]; an empty value hides its row
    function infoRows() {
        const rows = [];
        rows.push(["host", I18n.tr("Host"), root.info.host ?? ""]);
        rows.push(["kernel", I18n.tr("Kernel"), root.info.kernel ?? ""]);
        for (const m of root.monitors) {
            rows.push(["monitor", m.name, monitorText(m)]);
        }
        rows.push(["uptime", I18n.tr("Uptime"), root.info.uptime ? root.uptime(Number(root.info.uptime)) : ""]);
        rows.push(["packages", I18n.tr("Packages"), root.info.packages ? I18n.tr("%1 from pacman", root.info.packages) : ""]);
        rows.push(["updates", I18n.tr("Updates"), updatesText()]);
        if (Updates.lastUpgrade !== null) {
            rows.push(["upgrade", I18n.tr("Last upgrade"), lastUpgradeText()]);
        }
        if (Updates.security.length) {
            rows.push(["security", I18n.tr("Security"), Updates.security.map(s => s.package).join(", ")]);
        }
        if (Updates.news.length) {
            rows.push(["news", I18n.tr("Arch news"), newsText()]);
        }
        if (Updates.flakeAge !== null) {
            rows.push(["flake", "flake.lock", flakeText()]);
        }
        return rows;
    }

    // Without a click on the title only the updates and what needs attention
    function shownRows() {
        const rows = infoRows();
        if (infoOpen) {
            return rows;
        }
        return rows.filter(([id]) => id === "updates" || needsAttention(id));
    }

    // Rows to look at: updates waiting, security fixes, Arch news, an old
    // upgrade or flake.lock
    function needsAttention(id) {
        if (id === "updates") {
            return Updates.total > 0;
        }
        if (id === "security" || id === "news") {
            return true;
        }
        if (id === "upgrade") {
            return Updates.upgradeStale;
        }
        if (id === "flake") {
            return Updates.flakeStale;
        }
        return false;
    }

    // "12 from pacman · 2 from the AUR", I18n.tr("Up to date")
    function updatesText() {
        if (!Updates.checked) {
            return I18n.tr("Checking…");
        }
        const sources = [[Updates.pacman, I18n.tr("%1 from pacman")], [Updates.aur, I18n.tr("%1 from the AUR")], [Updates.flatpak, I18n.tr("%1 from Flatpak")]];
        const parts = sources.filter(([n]) => n > 0).map(([n, text]) => text.replace("%1", n));
        return parts.length ? parts.join(" · ") : I18n.tr("Up to date");
    }

    // Every 2 seconds: CPU, memory, swap, disks, temperatures, GPU
    Process {
        id: reading

        running: true
        command: ["sh", "-c", `head -1 /proc/stat
grep -E '^(MemTotal|MemAvailable|SwapTotal|SwapFree):' /proc/meminfo
df -B1 --output=source,size,used,target / "$HOME" | tail -n +2 | awk '!seen[$1]++ {$1 = "disk"; print}'
for h in /sys/class/hwmon/hwmon*; do
    case $(cat "$h/name") in
        coretemp|k10temp|zenpower) echo "cputemp $(cat "$h/temp1_input")"; break ;;
    esac
done
gpu=name,utilization.gpu,memory.used,memory.total,temperature.gpu
command -v nvidia-smi >/dev/null && echo "gpu $(nvidia-smi --query-gpu=$gpu --format=csv,noheader,nounits | head -1)"`]
        stdout: StdioCollector {
            onStreamFinished: {
                const kb = {};
                const disks = [];
                for (const line of text.trim().split("\n")) {
                    const f = line.trim().split(/\s+/);
                    if (f[0] === "cpu") {
                        const n = f.slice(1).map(Number);
                        const total = n.reduce((a, b) => a + b, 0), busy = total - n[3] - n[4];
                        if (root.lastCpu && total > root.lastCpu[1]) {
                            root.cpu = (busy - root.lastCpu[0]) / (total - root.lastCpu[1]);
                        }
                        root.lastCpu = [busy, total];
                    } else if (f[0].endsWith(":")) {
                        kb[f[0].slice(0, -1)] = Number(f[1]) * 1024;
                    } else if (f[0] === "disk") {
                        disks.push({
                            total: Number(f[1]),
                            used: Number(f[2]),
                            target: f.slice(3).join(" ")
                        });
                    } else if (f[0] === "cputemp") {
                        root.cpuTemp = Math.round(Number(f[1]) / 1000);
                    } else if (f[0] === "gpu") {
                        const g = line.slice(4).split(",").map(s => s.trim());
                        root.gpu = {
                            name: g[0],
                            load: Number(g[1]) / 100,
                            memUsed: Number(g[2]) * 1048576,
                            memTotal: Number(g[3]) * 1048576,
                            temp: Number(g[4])
                        };
                    }
                }
                root.mem = {
                    total: kb.MemTotal,
                    used: kb.MemTotal - kb.MemAvailable
                };
                root.swap = {
                    total: kb.SwapTotal,
                    used: kb.SwapTotal - kb.SwapFree
                };
                root.disks = disks;
            }
        }
    }

    Timer {
        interval: 2000
        repeat: true
        running: true
        onTriggered: reading.running = true
    }

    Header {
        glyph: Theme.glyph(0xf303) //
        accent: Theme.blue
        title: root.info.os ?? I18n.tr("System")
        expandable: true
        expanded: root.infoOpen
        onClicked: root.infoOpen = !root.infoOpen

        IconButton {
            glyph: Theme.glyph(0xf0493) // 󰒓
            onClicked: root.open("settings")
        }
        IconButton {
            glyph: Theme.glyph(0xf0425) // 󰐥
            accent: Theme.red
            active: hovered
            onClicked: root.open("power")
        }
    }

    // At a glance: the names as wide as the longest of them, in any language
    RowLayout {
        id: glance

        readonly property var rows: root.shownRows()

        Layout.fillWidth: true
        spacing: 14

        ColumnLayout {
            spacing: 6

            Repeater {
                model: glance.rows

                delegate: Label {
                    required property var modelData

                    Layout.preferredHeight: 18
                    text: modelData[1]
                    color: Theme.overlay1
                }
            }
        }
        ColumnLayout {
            spacing: 6

            Repeater {
                model: glance.rows

                delegate: Label {
                    required property var modelData

                    Layout.preferredHeight: 18
                    Layout.fillWidth: true
                    text: modelData[2]
                    color: {
                        if (modelData[0] === "news") {
                            return Theme.red;
                        }
                        if (root.needsAttention(modelData[0])) {
                            return Theme.peach;
                        }
                        return Theme.text;
                    }
                }
            }
        }
    }

    // Tiles of one size, two in a row
    GridLayout {
        Layout.fillWidth: true
        Layout.topMargin: 6
        columns: 2
        columnSpacing: 6
        rowSpacing: 6

        // Opens the Bluetooth menu, its circle turns Bluetooth on and off
        QuickTile {
            id: bluetooth

            readonly property bool on: root.adapter?.enabled ?? false
            readonly property var connected: (root.adapter?.devices.values ?? []).filter(d => d.connected)
            readonly property var device: connected.length === 1 ? connected[0] : null

            visible: !!root.adapter || root.bluetoothHardware
            glyph: {
                if (!on) {
                    return 0xf00b2; // 󰂲
                }
                if (connected.length > 0) {
                    return 0xf00b1; // 󰂱
                }
                return 0xf00af; // 󰂯
            }
            title: "Bluetooth"
            note: device?.batteryAvailable ? `${Math.round(device.battery * 100)} %` : ""
            detail: {
                // The menu says why, and what to do
                if (!root.adapter) {
                    return I18n.tr("No adapter");
                }
                if (!on) {
                    return I18n.tr("Off");
                }
                if (device) {
                    return device.name;
                }
                if (connected.length > 0) {
                    return I18n.tr("%1 connected", connected.length);
                }
                return I18n.tr("On");
            }
            checked: on
            available: !!root.adapter
            expandable: true
            accent: Theme.blue
            onClicked: root.open("bluetooth")
            onToggled: root.adapter.enabled = !on
        }
        QuickTile {
            glyph: 0xf030c // 󰌌
            title: I18n.tr("Keyboard")
            detail: I18n.tr("On the screen")
            onToggled: {
                Quickshell.execDetached([Quickshell.shellPath("osk.sh")]);
                root.close();
            }
        }
        QuickTile {
            glyph: Awake.manual ? 0xf0176 : 0xf04b2 // 󰅶 / 󰒲
            title: I18n.tr("Stay awake")
            detail: Awake.manual ? I18n.tr("No lock") : I18n.tr("Off")
            checked: Awake.manual
            onToggled: Awake.manual = !Awake.manual
        }
        // Its circle turns it on or off until the next sunset or sunrise
        // (night-light.py), a click elsewhere on it shows the schedule
        QuickTile {
            glyph: 0xf0594 // 󰖔
            title: I18n.tr("Night light")
            detail: {
                if (!root.nightLight) {
                    return root.nightProblemText();
                }
                const t = root.nightTimes;
                if (!t?.from) {
                    return root.nightLight.on ? I18n.tr("On") : I18n.tr("Off");
                }
                if (root.nightLight.on) {
                    return I18n.tr("Until %1", t.until);
                }
                if (t.night) {
                    return I18n.tr("Off tonight");
                }
                return I18n.tr("From %1", t.from);
            }
            checked: root.nightLight?.on ?? false
            available: !!root.nightLight
            expandable: true
            expanded: root.nightOpen
            onClicked: root.nightOpen = !root.nightOpen
            accent: Theme.peach
            onToggled: {
                const on = !root.nightLight.on;
                root.nightLight = {
                    on: on
                };
                if (on) {
                    Quickshell.execDetached(["hyprctl", "hyprsunset", "temperature", String(root.nightTemperature)]);
                } else {
                    Quickshell.execDetached(["hyprctl", "hyprsunset", "identity"]);
                }
            }
        }
        // The sensors, on devices that have them (screen-sensors.py)
        QuickTile {
            visible: ScreenSensors.canRotate
            glyph: 0xf0450 // 󰑐
            title: I18n.tr("Auto-rotate")
            detail: ScreenSensors.rotate ? I18n.tr("In tablet mode") : I18n.tr("Off")
            checked: ScreenSensors.rotate
            onToggled: ScreenSensors.set("rotate", !ScreenSensors.rotate)
        }
        QuickTile {
            visible: ScreenSensors.canDim
            glyph: 0xf00df // 󰃟
            title: I18n.tr("Auto brightness")
            detail: ScreenSensors.dim ? I18n.tr("By the light around") : I18n.tr("Off")
            checked: ScreenSensors.dim
            onToggled: ScreenSensors.set("brightness", !ScreenSensors.dim)
        }
    }

    // The night light's schedule, from the click on it
    Rectangle {
        Layout.fillWidth: true
        visible: root.nightOpen
        implicitHeight: nightColumn.implicitHeight + 20
        radius: 8
        color: Theme.alpha(Theme.peach, 0.08)

        ColumnLayout {
            id: nightColumn

            readonly property var t: root.nightTimes

            anchors.fill: parent
            anchors.margins: 10
            spacing: 6

            // First, as the schedule does nothing until that's solved
            Label {
                visible: text !== ""
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
                text: root.nightProblemHelp()
                color: Theme.peach
            }
            Label {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
                font.bold: true
                text: {
                    const t = nightColumn.t;
                    if (!t) {
                        return I18n.tr("No schedule: night-light.py isn't running");
                    }
                    if (t.schedule === "off") {
                        return I18n.tr("Only by hand");
                    }
                    if (!t.from) {
                        return t.night ? I18n.tr("On all day: the sun doesn't rise today") : I18n.tr("Off all day: the sun doesn't set today");
                    }
                    if (t.place) {
                        return I18n.tr("On from %1 (sunset) until %2 (sunrise)", t.from, t.until);
                    }
                    return I18n.tr("On from %1 until %2", t.from, t.until);
                }
            }
            // Where the times come from, and where to change that
            Label {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                elide: Text.ElideNone
                color: Theme.subtext0
                text: {
                    const t = nightColumn.t;
                    if (!t) {
                        return "";
                    }
                    let why;
                    if (t.schedule === "times") {
                        why = I18n.tr("The times set in Machine Settings.");
                    } else if (t.schedule === "off") {
                        why = I18n.tr("It doesn't turn on by itself: set so in Machine Settings.");
                    } else if (t.placeFrom === "machine") {
                        why = I18n.tr("Today's sunset and sunrise in %1, this computer's location in Machine Settings.", t.place);
                    } else if (t.placeFrom === "calendar") {
                        why = I18n.tr("Today's sunset and sunrise in %1, the calendar's weather location: Machine Settings has no location.", t.place);
                    } else {
                        why = I18n.tr("Fixed times, as no location is set to work out the sunset and sunrise.");
                    }
                    return I18n.tr("%1 Warmer colours at %2 K.", why, t.temperature ?? root.nightTemperature);
                }
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                IconButton {
                    visible: nightColumn.t?.schedule === "sun"
                    glyph: Theme.glyph(0xf034e) // 󰍎
                    text: I18n.tr("Location")
                    onClicked: root.openSettings("location")
                }
                IconButton {
                    glyph: Theme.glyph(0xf0493) // 󰒓
                    text: I18n.tr("Night light settings")
                    onClicked: root.openSettings("night")
                }
            }
        }
    }

    // hyprsunset's state: on when it tints, i.e. no identity matrix and a
    // temperature below its default of 6000 K. hyprctl fails without it:
    // then whether it's installed at all.
    Process {
        running: true
        command: ["sh", "-c", `if hyprctl hyprsunset identity get; then
    hyprctl hyprsunset temperature
elif command -v hyprsunset >/dev/null; then
    echo stopped
else
    echo missing
fi`]
        stdout: StdioCollector {
            onStreamFinished: {
                const lines = text.trim().split("\n");
                const last = lines[lines.length - 1];
                if (last === "missing" || last === "stopped") {
                    root.nightProblem = last;
                    return;
                }
                const [identity, kelvin] = lines;
                if (identity === "true" || identity === "false") {
                    root.nightLight = {
                        on: identity === "false" && parseInt(kelvin) < 6000
                    };
                }
            }
        }
    }

    // Today's sunset and sunrise at the location (night-light.py)
    FileView {
        path: `${Quickshell.env("XDG_RUNTIME_DIR")}/night-light.json`
        printErrors: false
        onLoaded: {
            try {
                root.nightTimes = JSON.parse(text());
            } catch (e) {}
        }
    }

    // A Bluetooth controller BlueZ doesn't list (the Bluetooth menu says why)
    Process {
        running: true
        command: ["sh", "-c", "ls -A /sys/class/bluetooth"]
        stdout: StdioCollector {
            onStreamFinished: root.bluetoothHardware = !!text.trim()
        }
    }

    // Brightness: a laptop's own screen and external monitors with DDC/CI
    // switched on (Ddc.qml; found a moment after the menu opens)
    SectionTitle {
        visible: !!root.backlight || ddc.names.length > 0 || ddc.loading
        Layout.topMargin: 6
        text: I18n.tr("Brightness")
    }
    Brightness {
        visible: !!root.backlight
        title: I18n.tr("Built-in screen")
        value: root.backlight ? root.backlight.percent / 100 : 0
        onMoved: v => {
            // backlight.py keeps it above dark, like the keys
            root.backlight = {
                percent: Math.max(2, Math.round(v * 100))
            };
            Quickshell.execDetached([Quickshell.shellPath("backlight.py"), "set", String(Math.round(v * 100))]);
        }
    }
    Repeater {
        model: ddc.names

        delegate: Brightness {
            required property string modelData

            title: [modelData, ddc.displays[modelData]?.model].filter(s => s).join(" · ")
            value: ddc.displays[modelData] ? ddc.value(modelData) : 0
            onMoved: v => ddc.set(modelData, v)
        }
    }

    // Placeholder while ddcutil looks for monitors (about a second)
    RowLayout {
        visible: ddc.loading
        Layout.fillWidth: true
        spacing: 8

        // A quarter-open ring, turning
        Shape {
            implicitWidth: 14
            implicitHeight: 14
            preferredRendererType: Shape.CurveRenderer

            ShapePath {
                strokeColor: Theme.yellow
                strokeWidth: 2
                fillColor: "transparent"
                capStyle: ShapePath.RoundCap

                PathAngleArc {
                    centerX: 7
                    centerY: 7
                    radiusX: 6
                    radiusY: 6
                    startAngle: 0
                    sweepAngle: 270
                }
            }

            RotationAnimation on rotation {
                from: 0
                to: 360
                duration: 900
                loops: Animation.Infinite
                running: ddc.loading
            }
        }
        Label {
            Layout.fillWidth: true
            text: I18n.tr("Looking for monitors…")
            color: Theme.subtext0
        }
    }

    Ddc {
        id: ddc
    }

    // backlight.py: the percent, nothing without a backlight
    Process {
        running: true
        command: [Quickshell.shellPath("backlight.py"), "get"]
        stdout: StdioCollector {
            onStreamFinished: {
                const percent = parseInt(text);
                if (!isNaN(percent)) {
                    root.backlight = {
                        percent: percent
                    };
                }
            }
        }
    }

    SectionTitle {
        Layout.topMargin: 6
        text: I18n.tr("Usage")
    }

    // Tiles like the switches', two in a row
    GridLayout {
        Layout.fillWidth: true
        columns: 2
        columnSpacing: 6
        rowSpacing: 6
        uniformCellWidths: true

        Usage {
            glyph: 0xf035b // 󰍛
            title: "CPU"
            detail: root.cpuText()
            value: root.cpu
            accent: Theme.blue
        }
        Usage {
            glyph: 0xf061a // 󰘚
            title: I18n.tr("Memory")
            detail: I18n.tr("%1 of %2", root.gib(root.mem.used), root.gib(root.mem.total))
            value: root.mem.used / root.mem.total
            accent: Theme.mauve
        }
        Usage {
            visible: root.swap.total > 0
            glyph: 0xf04e1 // 󰓡
            title: "Swap"
            detail: I18n.tr("%1 of %2", root.gib(root.swap.used), root.gib(root.swap.total))
            value: root.swap.total ? root.swap.used / root.swap.total : 0
            accent: Theme.lavender
        }
        Repeater {
            model: root.disks

            delegate: Usage {
                required property var modelData

                glyph: 0xf02ca // 󰋊
                title: I18n.tr("Disk %1", modelData.target)
                detail: I18n.tr("%1 of %2", root.gib(modelData.used), root.gib(modelData.total))
                value: modelData.used / modelData.total
                accent: Theme.teal
            }
        }
        Usage {
            visible: !!root.gpu
            glyph: 0xf08ae // 󰢮
            title: "GPU"
            detail: {
                const gpu = root.gpu;
                if (!gpu) {
                    return "";
                }
                return `${root.gib(gpu.memUsed)} · ${gpu.temp} °C`;
            }
            value: root.gpu?.load ?? 0
            accent: Theme.green
        }
    }

    // Buttons of one size: three in a row, or two by two with an update
    GridLayout {
        Layout.fillWidth: true
        Layout.topMargin: 4
        columns: Updates.total > 0 ? 2 : 3
        columnSpacing: 6
        rowSpacing: 6
        uniformCellWidths: true

        IconButton {
            Layout.fillWidth: true
            glyph: Theme.glyph(0xf00e2) // 󰃢
            text: I18n.tr("Clean up")
            onClicked: {
                Menus.toggle("cleanup");
                root.close();
            }
        }
        IconButton {
            Layout.fillWidth: true
            glyph: Theme.glyph(0xf02ca) // 󰋊
            text: I18n.tr("Drives")
            onClicked: {
                Menus.toggle("disks");
                root.close();
            }
        }
        IconButton {
            Layout.fillWidth: true
            glyph: Theme.glyph(0xf0128) // 󰄨
            text: I18n.tr("System monitor")
            onClicked: {
                Quickshell.execDetached(["kitty", "btop"]);
                root.close();
            }
        }
        IconButton {
            Layout.fillWidth: true
            visible: Updates.total > 0
            glyph: Theme.glyph(0xf06b0) // 󰚰
            text: I18n.tr("Update")
            accent: Theme.peach
            active: true
            // With Arch news: those first (updates.qml)
            onClicked: {
                if (Updates.news.length) {
                    Menus.toggle("updates");
                } else {
                    Updates.update();
                }
                root.close();
            }
        }
    }

    // One screen: name and percentage above a slider
    component Brightness: ColumnLayout {
        id: brightness

        property string title
        property real value
        signal moved(real value)

        Layout.fillWidth: true
        spacing: 4

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Label {
                text: Theme.glyph(0xf00e0) // 󰃠
                color: Theme.yellow
            }
            Label {
                Layout.fillWidth: true
                text: brightness.title
                font.bold: true
            }
            Label {
                text: `${Math.round(brightness.value * 100)} %`
                color: Theme.subtext0
            }
        }

        Slider {
            Layout.fillWidth: true
            value: brightness.value
            accent: Theme.yellow
            onMoved: v => brightness.moved(v)
        }
    }

    // One resource: its name and how much of it is used, the figures, a bar
    component Usage: Rectangle {
        id: usage

        property int glyph
        property string title
        property string detail
        property real value
        property color accent

        Layout.fillWidth: true
        implicitHeight: usageColumn.implicitHeight + 16
        radius: 10
        color: Theme.alpha(Theme.surface0, 0.5)

        ColumnLayout {
            id: usageColumn

            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: 10
            anchors.verticalCenter: parent.verticalCenter
            spacing: 2

            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Label {
                    text: Theme.glyph(usage.glyph)
                    color: usage.accent
                }
                Label {
                    Layout.fillWidth: true
                    text: usage.title
                    font.bold: true
                }
                Label {
                    text: `${Math.round(usage.value * 100)} %`
                    font.pixelSize: 11
                    color: Theme.subtext0
                }
            }
            Label {
                Layout.fillWidth: true
                text: usage.detail
                font.pixelSize: 11
                color: Theme.subtext0
            }
            Rectangle {
                Layout.fillWidth: true
                Layout.topMargin: 2
                implicitHeight: 4
                radius: 2
                color: Theme.surface1

                Rectangle {
                    width: parent.width * Math.max(0, Math.min(1, usage.value))
                    height: parent.height
                    radius: 2
                    color: usage.accent

                    Behavior on width {
                        NumberAnimation {
                            duration: 300
                            easing.type: Easing.OutCubic
                        }
                    }
                }
            }
        }
    }
}
