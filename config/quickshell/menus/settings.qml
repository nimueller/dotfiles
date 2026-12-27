//@ pragma Env QT_QUICK_BACKEND=software
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io

// Machine Settings: this machine's own settings, which stay out of git.
// Displays (arrangement, mode, scale, rotation, VRR, HDR, workspaces, the
// main monitor for notifications and XWayland), environment
// variables (e.g. drivers), autostart programs, the laptop and touch mode
// (config/hypr/modes.lua: detected, or forced on or off) with the touchpad
// (right click in the corner or with two fingers, tapping, scrolling and its
// speed, typing), the location (weather and night light), the night light's
// schedule, the bar, the language of the shell, when to warn
// about memory, the CPU and the disk and which notifications to hide (read
// by the shell through LocalSettings.qml), written to
// config/hypr/local.lua (see local.example.lua) between
// "-- BEGIN settings" and "-- END settings"; anything else in that file is
// kept. Apply tries the displays right away and goes back unless kept
// within 15 seconds. The profile picture on the lock screen is ~/.face
// instead, changed right away (face.py). Opened from the launcher or with
// `toggle.sh settings`.
ShellRoot {
    id: root

    readonly property string home: Quickshell.env("HOME")
    // Another file can be given to try the app out
    readonly property string path: Quickshell.env("MACHINE_SETTINGS_FILE") || `${home}/.config/hypr/local.lua`

    property string page: "displays"
    Component.onCompleted: {
        if (Menus.settingsPage) {
            page = Menus.settingsPage;
        }
        Menus.settingsPage = "";
    }
    // { desc, name, connected, enabled, mode, x, y, scale, transform, vrr, wideColor, hdr, workspaces, main, modes }
    property var monitors: []
    // what each connected monitor supports, by port: { vrr, wideColor, hdr }, missing if unknown
    property var caps: ({})
    property var env: [] // [[name, value]]
    property var autostart: [] // ["command"]
    property string language: "system" // "en", "de" or "system", see I18n.qml
    property var bar: ({
            windowTitle: false
        })
    property var location: null // { name, lat, lon }, see LocalSettings.qml
    property var nightLight: LocalSettings.nightLightDefaults // see LocalSettings.qml
    property var nightTimes: null // night-light.py's state, for today's sunset and sunrise
    property var locationResults: [] // Open-Meteo's geocoding results
    property string locationError: ""
    property var modes: ({}) // laptop, touch: true | false when forced, missing when detected
    // Hyprland's input:touchpad options set here, e.g. clickfinger_behavior: false; missing ones as by default
    property var touchpad: ({})
    property var warnings: LocalSettings.withDefaults({}) // see LocalSettings.qml
    property var deviceNames: ({}) // { key: name }, see LocalSettings.qml
    // The devices on the Devices page: those reporting a battery now
    // (Batteries.qml) and those named before, by key. Only set when the list
    // changes, so the fields aren't made anew while typing.
    property var deviceKeys: []
    property var rules: [] // notification rules: { app, text, action }, see LocalSettings.qml
    property string trackAction: "popup" // the rule for track announcements, "" for none
    property var recentApps: [] // apps in the notification history, newest first
    property int selected: 0
    property bool dirty: false
    property string status: ""
    property bool scrollTried: false // the scrolling speed was changed live and not saved yet
    property int faceVersion: 0 // to load ~/.face again once it's replaced

    // Apply: the live state before it, and the countdown to go back to it
    property var before: []
    property int countdown: 0

    readonly property var languageNames: ({
            en: "English",
            de: "Deutsch"
        })
    readonly property var scales: [1, 1.25, 1.333333, 1.5, 1.6, 1.75, 2, 2.5, 3]
    readonly property var rotations: [
        {
            text: I18n.tr("None"),
            value: 0
        },
        {
            text: "90°",
            value: 1
        },
        {
            text: "180°",
            value: 2
        },
        {
            text: "270°",
            value: 3
        }
    ]

    // local.lua ------------------------------------------------------------------

    function luaString(s) {
        return `"${String(s).replace(/\\/g, "\\\\").replace(/"/g, '\\"').replace(/\n/g, "\\n")}"`;
    }

    function shellQuote(s) {
        return `'${String(s).replace(/'/g, "'\\''")}'`;
    }

    function monitorLua(m) {
        const f = [`output = ${luaString("desc:" + m.desc)}`];
        if (!m.enabled) {
            f.push("disabled = true");
        } else {
            f.push(`mode = ${luaString(m.mode)}`, `position = "${m.x}x${m.y}"`, `scale = ${m.scale}`);
            if (m.transform) {
                f.push(`transform = ${m.transform}`);
            }
            if (m.vrr) {
                f.push("vrr = 1");
            }
            if (m.wideColor) {
                f.push("supports_wide_color = 1");
            }
            if (m.hdr) {
                f.push("supports_hdr = 1");
            }
            // Wide colour and HDR need 10 bits: in 8-bit mode Hyprland warns,
            // and a fullscreen window that cm_auto_hdr switches the monitor
            // to HDR for shows banding and wrong colours.
            if (m.wideColor || m.hdr) {
                f.push("bitdepth = 10");
            }
        }
        return `hl.monitor({ ${f.join(", ")} })`;
    }

    // "1-9, 12" -> [1, 2, ..., 9, 12]
    function workspaceList(text) {
        const list = [];
        for (const part of (text || "").split(",")) {
            const [a, b] = part.split("-").map(s => parseInt(s.trim()));
            if (!isNaN(a)) {
                for (let w = a; w <= (isNaN(b) ? a : b) && w - a < 100; w++) {
                    list.push(w);
                }
            }
        }
        return list;
    }

    function saved() {
        return {
            monitors: monitors.map(m => ({
                        desc: m.desc,
                        name: m.name,
                        enabled: m.enabled,
                        mode: m.mode,
                        x: m.x,
                        y: m.y,
                        scale: m.scale,
                        transform: m.transform,
                        vrr: m.vrr,
                        wideColor: m.wideColor,
                        hdr: m.hdr,
                        workspaces: m.workspaces,
                        main: m.main
                    })),
            env: env.filter(e => e[0].trim()),
            autostart: autostart.filter(c => c.trim()),
            modes: modes,
            touchpad: touchpad,
            language: language,
            bar: bar,
            location: location,
            nightLight: nightLight,
            warnings: warnings,
            deviceNames: givenDeviceNames(),
            notifications: {
                rules: rules.filter(r => r.app.trim() || r.text.trim()),
                tracks: trackAction
            }
        };
    }

    function block() {
        const s = saved();
        const header = "-- BEGIN settings: written by Machine Settings, change them there";
        const lines = [header, `-- settings: ${JSON.stringify(s)}`];
        if (s.monitors.length) {
            lines.push("", "-- Displays", ...s.monitors.map(monitorLua));
        }
        // Without it, the cursor and the first windows start on whichever
        // monitor came up first, even one that is switched off
        const main = s.monitors.find(m => m.main && m.enabled);
        if (main) {
            const monitor = luaString("desc:" + main.desc);
            lines.push(`hl.config({ cursor = { default_monitor = ${monitor} } })`);
        }
        // Workspaces on their monitor; the first opens there by default
        const rules = [];
        for (const m of s.monitors.filter(m => m.enabled)) {
            const monitor = luaString("desc:" + m.desc);
            workspaceList(m.workspaces).forEach((w, i) => {
                const isDefault = i === 0 ? ", default = true" : "";
                rules.push(`hl.workspace_rule({ workspace = "${w}", monitor = ${monitor}${isDefault} })`);
            });
        }
        if (rules.length) {
            lines.push("", "-- Workspaces", ...rules);
        }
        if (s.env.length) {
            const env = s.env.map(([k, v]) => `hl.env(${luaString(k.trim())}, ${luaString(v)})`);
            lines.push("", "-- Environment", ...env);
        }
        const forced = Object.entries(s.modes).map(([k, v]) => `${k} = ${v}`);
        if (forced.length) {
            const call = `require("modes").set({ ${forced.join(", ")} })`;
            lines.push("", "-- Laptop and touch mode, forced (modes.lua)", call);
        }
        const touchpad = Object.entries(s.touchpad).map(([k, v]) => `${k} = ${v}`);
        if (touchpad.length) {
            const call = `require("modes").touchpad({ ${touchpad.join(", ")} })`;
            lines.push("", "-- Touchpad (modes.lua applies it after the modes)", call);
        }
        if (s.autostart.length) {
            const starts = s.autostart.map(c => {
                const command = luaString("after-unlock " + shellQuote(c.trim()));
                return `    hl.exec_cmd(${command})`;
            });
            lines.push("", "-- Autostart", 'hl.on("hyprland.start", function()', ...starts, "end)");
        }
        lines.push("-- END settings");
        return lines.join("\n");
    }

    function save() {
        const text = file.loaded ? file.text() : "-- This machine's settings, not in git (see local.example.lua)\n\n";
        const re = /-- BEGIN settings[\s\S]*?-- END settings\n?/;
        file.setText(re.test(text) ? text.replace(re, block() + "\n") : `${text.replace(/\n*$/, "\n\n")}${block()}\n`);
        dirty = false;
        scrollTried = false;
        status = I18n.tr("Saved. Environment and autostart changes apply at the next login.");
    }

    // The saved settings, merged with the monitors connected right now
    function load(live) {
        let s = {
            monitors: [],
            env: [],
            autostart: []
        };
        const match = (file.loaded ? file.text() : "").match(/^-- settings: (.*)$/m);
        if (match) {
            try {
                s = Object.assign(s, JSON.parse(match[1]));
            } catch (e) {}
        }
        const list = [];
        for (const l of live) {
            const m = s.monitors.find(m => m.desc === l.description);
            const liveMode = `${l.width}x${l.height}@${l.refreshRate.toFixed(2)}`;
            list.push({
                desc: l.description,
                name: l.name,
                connected: true,
                enabled: m ? m.enabled : !l.disabled,
                mode: m?.mode ?? liveMode,
                x: m?.x ?? l.x,
                y: m?.y ?? l.y,
                scale: m?.scale ?? l.scale,
                transform: m?.transform ?? l.transform,
                vrr: m?.vrr ?? !!l.vrr,
                wideColor: m?.wideColor ?? false,
                hdr: m?.hdr ?? false,
                workspaces: m?.workspaces ?? "",
                main: m?.main ?? false,
                modes: l.availableModes.map(a => a.replace(/Hz$/, ""))
            });
        }
        for (const m of s.monitors) {
            if (!list.some(l => l.desc === m.desc)) {
                list.push(Object.assign({
                    connected: false,
                    modes: []
                }, m));
            }
        }
        monitors = list;
        env = s.env;
        bar = Object.assign({
            windowTitle: false
        }, s.bar);
        location = s.location ?? null;
        nightLight = Object.assign({}, LocalSettings.nightLightDefaults, s.nightLight);
        modes = s.modes ?? {};
        touchpad = s.touchpad ?? {};
        warnings = LocalSettings.withDefaults(s.warnings);
        deviceNames = s.deviceNames ?? {};
        updateDeviceKeys();
        autostart = s.autostart;
        trackAction = s.notifications?.tracks ?? "popup";
        language = s.language ?? "system";
        rules = (s.notifications?.rules ?? []).map(r => ({
                    app: r.app ?? "",
                    text: r.text ?? "",
                    action: r.action ?? "hide"
                }));
        selected = Math.max(0, list.findIndex(m => m.connected));
    }

    // The names typed in, without the empty ones
    function givenDeviceNames() {
        const given = {};
        for (const [key, name] of Object.entries(deviceNames)) {
            if (name.trim() !== "") {
                given[key] = name.trim();
            }
        }
        return given;
    }

    function updateDeviceKeys() {
        const keys = Batteries.devices.map(device => device.key);
        for (const key of Object.keys(deviceNames)) {
            if (!keys.includes(key)) {
                keys.push(key);
            }
        }
        if (JSON.stringify(keys) !== JSON.stringify(deviceKeys)) {
            deviceKeys = keys;
        }
    }

    // The device of a key, null while it doesn't report a battery
    function deviceOf(key) {
        return Batteries.devices.find(device => device.key === key) ?? null;
    }

    function nameDevice(key, name) {
        if (name === (deviceNames[key] ?? "")) {
            return;
        }
        deviceNames = Object.assign({}, deviceNames, {
            [key]: name
        });
        dirty = true;
    }

    function forgetDevice(key) {
        const remaining = Object.assign({}, deviceNames);
        delete remaining[key];
        deviceNames = remaining;
        updateDeviceKeys();
        dirty = true;
    }

    Connections {
        target: Batteries

        function onDevicesChanged() {
            root.updateDeviceKeys();
        }
    }

    // warn("cpu", { percent: 90 }); a disk level by its index
    function warn(group, props) {
        warnings = Object.assign({}, warnings, {
            [group]: Object.assign({}, warnings[group], props)
        });
        dirty = true;
    }

    function warnDisk(index, props) {
        warn("disk", {
            levels: warnings.disk.levels.map((l, i) => i === index ? Object.assign({}, l, props) : l)
        });
    }

    function searchLocation(query) {
        locationError = "";
        const xhr = new XMLHttpRequest();
        xhr.onreadystatechange = () => {
            if (xhr.readyState !== XMLHttpRequest.DONE) {
                return;
            }
            try {
                if (xhr.status !== 200) {
                    throw new Error();
                }
                locationResults = JSON.parse(xhr.responseText).results ?? [];
                if (!locationResults.length) {
                    locationError = I18n.tr("No place called “%1” found", query);
                }
            } catch (e) {
                locationError = I18n.tr("Couldn't reach the location search");
            }
        };
        const search = `https://geocoding-api.open-meteo.com/v1/search?count=6&language=${I18n.language}&format=json`;
        xhr.open("GET", `${search}&name=${encodeURIComponent(query)}`);
        xhr.send();
    }

    function night(props) {
        nightLight = Object.assign({}, nightLight, props);
        dirty = true;
    }

    // "7:5" or "0705" -> "07:05", "" if it isn't a time
    function clockTime(text) {
        const m = text.trim().match(/^(\d{1,2}):?(\d{2})$/);
        return m && +m[1] < 24 && +m[2] < 60 ? `${m[1].padStart(2, "0")}:${m[2]}` : "";
    }

    function changeRule(index, props) {
        rules = rules.map((r, i) => i === index ? Object.assign({}, r, props) : r);
        dirty = true;
    }

    // A number of the warnings' limits
    component NumberField: InputField {
        required property real value
        signal edited(real value)

        Layout.preferredWidth: 56
        text: String(value)
        // Typing ends the binding: follow loads and Defaults by hand
        onValueChanged: if (parseFloat(text.replace(",", ".")) !== value) {
            text = String(value);
        }
        onTextChanged: {
            const v = parseFloat(text.replace(",", "."));
            if (!isNaN(v) && v >= 0 && v !== value) {
                edited(v);
            }
        }
    }

    // The touchpad's scrolling speed, null for the default; tried right away
    function scrollFactor(f) {
        const t = Object.assign({}, touchpad);
        if (f === null || f === 1) {
            delete t.scroll_factor;
        } else {
            t.scroll_factor = f;
        }
        touchpad = t;
        dirty = true;
        scrollTried = true;
        run([`hl.config({ input = { touchpad = { scroll_factor = ${f ?? 1} } } })`]);
    }

    function change(index, props) {
        const list = monitors.slice();
        list[index] = Object.assign({}, list[index], props);
        monitors = list;
        dirty = true;
    }

    // Whether monitor m supports a feature (vrr, wideColor, hdr); yes if unknown
    function supports(m, feature) {
        return !m?.connected || root.caps[m.name]?.[feature] !== false;
    }

    // Two modes are the same if resolution and rounded refresh rate match
    function sameMode(a, b) {
        const p = s => {
            const [res, hz] = s.split("@");
            return `${res}@${Math.round(parseFloat(hz || "60"))}`;
        };
        return p(a) === p(b);
    }

    // Apply ----------------------------------------------------------------------

    function apply() {
        if (!monitors.some(m => m.connected && m.enabled)) {
            status = I18n.tr("At least one monitor has to stay on.");
            return;
        }
        snapshot.running = true; // remembers the live state, then applies
    }

    function run(lines) {
        Quickshell.execDetached(["hyprctl", "--batch", lines.map(l => `eval ${l}`).join(" ; ")]);
    }

    Process {
        id: snapshot

        command: ["hyprctl", "monitors", "all", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    root.before = JSON.parse(text).map(l => ({
                                desc: l.description,
                                enabled: !l.disabled,
                                mode: `${l.width}x${l.height}@${l.refreshRate.toFixed(2)}`,
                                x: l.x,
                                y: l.y,
                                scale: l.scale,
                                transform: l.transform,
                                vrr: !!l.vrr
                            }));
                } catch (e) {
                    root.before = [];
                }
                root.run(root.monitors.filter(m => m.connected).map(root.monitorLua));
                root.countdown = 15;
            }
        }
    }

    Timer {
        interval: 1000
        repeat: true
        running: root.countdown > 0
        onTriggered: {
            if (--root.countdown === 0) {
                root.revert();
            }
        }
    }

    function keep() {
        countdown = 0;
        status = I18n.tr("Applied. Save to keep it after the next login.");
    }

    function revert() {
        countdown = 0;
        run(before.map(monitorLua));
        status = I18n.tr("Went back to the previous display settings.");
    }

    // Data -----------------------------------------------------------------------

    FileView {
        id: file

        path: root.path
        blockLoading: true
        printErrors: false
    }

    // What night-light.py works out from the saved settings, again after Save
    FileView {
        path: `${Quickshell.env("XDG_RUNTIME_DIR")}/night-light.json`
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            try {
                root.nightTimes = JSON.parse(text());
            } catch (e) {}
        }
    }

    Process {
        running: true
        command: ["hyprctl", "monitors", "all", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    root.load(JSON.parse(text));
                } catch (e) {
                    root.load([]);
                }
            }
        }
    }

    // "DP-1 vrr=1 wide=1 hdr=0" for each connected monitor
    Process {
        running: true
        command: [Quickshell.shellPath("monitor-caps.py")]
        stdout: StdioCollector {
            onStreamFinished: {
                const keys = {
                    vrr: "vrr",
                    wide: "wideColor",
                    hdr: "hdr"
                };
                const caps = {};
                for (const line of text.trim().split("\n").filter(l => l)) {
                    const [name, ...fields] = line.split(" ");
                    caps[name] = {};
                    for (const f of fields) {
                        const [k, v] = f.split("=");
                        if (keys[k]) {
                            caps[name][keys[k]] = v === "1";
                        }
                    }
                }
                root.caps = caps;
            }
        }
    }

    // The notification history (NotificationStore.qml), for its apps
    FileView {
        path: `${root.home}/.cache/quickshell-notifications.json`
        blockLoading: true
        printErrors: false
        onLoaded: {
            try {
                const apps = JSON.parse(text()).entries.map(e => e.app).filter(a => a);
                root.recentApps = apps.filter((a, i) => apps.indexOf(a) === i).slice(0, 12);
            } catch (e) {}
        }
    }

    // Picks an image and makes it ~/.face
    Process {
        id: face

        command: ["/usr/bin/python3", Quickshell.shellPath("face.py")]
        stdout: StdioCollector {
            onStreamFinished: if (text.trim() === "saved") {
                root.faceVersion++;
                root.status = I18n.tr("Profile picture changed. The lock screen shows it from the next lock.");
            }
        }
        stderr: StdioCollector {
            onStreamFinished: if (text.trim()) {
                root.status = I18n.tr("Couldn't change the profile picture: %1", text.trim().split("\n").pop());
            }
        }
    }

    // A scrolling speed tried but not saved: the config's again
    function quit() {
        if (scrollTried) {
            Quickshell.execDetached(["hyprctl", "reload"]);
        }
        Menus.close("settings");
    }

    // Window ---------------------------------------------------------------------

    FloatingWindow {
        id: window

        title: I18n.tr("Machine Settings")
        implicitWidth: 860
        implicitHeight: 600
        color: Theme.base
        onVisibleChanged: if (!visible) {
            root.quit();
        }

        WindowClose {
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.margins: 10
            z: 1
            onClicked: root.quit()
        }

        RowLayout {
            anchors.fill: parent
            spacing: 0

            // Pages
            Rectangle {
                Layout.fillHeight: true
                Layout.preferredWidth: 190
                color: Theme.mantle

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 4

                    Header {
                        Layout.bottomMargin: 10
                        glyph: Theme.glyph(0xf0493) // 󰒓
                        accent: Theme.lavender
                        title: I18n.tr("Settings")
                    }

                    Repeater {
                        model: [
                            {
                                id: "displays",
                                text: I18n.tr("Displays"),
                                glyph: 0xf0379
                            },
                            {
                                id: "env",
                                text: I18n.tr("Environment"),
                                glyph: 0xf0169
                            },
                            {
                                id: "autostart",
                                text: I18n.tr("Autostart"),
                                glyph: 0xf040a
                            },
                            {
                                id: "modes",
                                text: I18n.tr("Laptop & touch"),
                                glyph: 0xf0322
                            },
                            {
                                id: "location",
                                text: I18n.tr("Location"),
                                glyph: 0xf034e
                            },
                            {
                                id: "night",
                                text: I18n.tr("Night light"),
                                glyph: 0xf0594
                            },
                            {
                                id: "bar",
                                text: I18n.tr("Bar"),
                                glyph: 0xf10a9
                            },
                            {
                                id: "warnings",
                                text: I18n.tr("Warnings"),
                                glyph: 0xf0026
                            },
                            {
                                id: "devices",
                                text: I18n.tr("Devices"),
                                glyph: 0xf037d
                            },
                            {
                                id: "notifications",
                                text: I18n.tr("Notifications"),
                                glyph: 0xf009b
                            },
                            {
                                id: "language",
                                text: I18n.tr("Language"),
                                glyph: 0xf05ca
                            },
                            {
                                id: "profile",
                                text: I18n.tr("Profile picture"),
                                glyph: 0xf0004
                            }
                        ]

                        delegate: Rectangle {
                            id: tab

                            required property var modelData
                            readonly property bool current: root.page === modelData.id

                            Layout.fillWidth: true
                            implicitHeight: 32
                            radius: 8
                            color: {
                                if (current) {
                                    return Theme.alpha(Theme.lavender, 0.15);
                                }
                                if (tabMouse.containsMouse) {
                                    return Theme.surface0;
                                }
                                return "transparent";
                            }

                            Row {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.leftMargin: 10
                                spacing: 10

                                Label {
                                    text: Theme.glyph(tab.modelData.glyph)
                                    color: tab.current ? Theme.lavender : Theme.overlay2
                                }
                                Label {
                                    text: tab.modelData.text
                                    color: tab.current ? Theme.text : Theme.subtext0
                                }
                            }

                            MouseArea {
                                id: tabMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.page = tab.modelData.id
                            }
                        }
                    }

                    Item {
                        Layout.fillHeight: true
                    }

                    Label {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        elide: Text.ElideNone
                        text: {
                            const file = root.page === "profile" ? "~/.face" : "config/hypr/local.lua";
                            return I18n.tr("Stored in %1, which stays out of git.", file);
                        }
                        font.pixelSize: 10
                        color: Theme.overlay0
                    }

                    // The file and its folder in their default apps
                    IconButton {
                        Layout.fillWidth: true
                        glyph: Theme.glyph(0xf024b) // 󰉋
                        text: I18n.tr("Hyprland folder")
                        onClicked: Quickshell.execDetached(["gio", "open", root.path.replace(/\/[^/]*$/, "")])
                    }
                    IconButton {
                        Layout.fillWidth: true
                        glyph: Theme.glyph(0xf03eb) // 󰏫
                        text: I18n.tr("Edit local.lua")
                        onClicked: Quickshell.execDetached(["gio", "open", root.path])
                    }
                }
            }

            ColumnLayout {
                // The space next to the sidebar, not the width of the content
                Layout.preferredWidth: 0
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.margins: 20
                spacing: 14

                // Displays -------------------------------------------------------
                ColumnLayout {
                    visible: root.page === "displays"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 14

                    SectionTitle {
                        text: I18n.tr("Arrangement — drag to move")
                    }

                    DisplayLayout {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 200
                        monitors: root.monitors
                        selected: root.selected
                        onPicked: index => root.selected = index
                        onMoved: (index, x, y) => root.change(index, {
                                x,
                                y
                            })
                    }

                    // The monitors, to pick one (also those switched off or not connected)
                    Flow {
                        Layout.fillWidth: true
                        spacing: 6

                        Repeater {
                            model: root.monitors

                            delegate: IconButton {
                                required property var modelData
                                required property int index

                                glyph: Theme.glyph(0xf0379)
                                text: modelData.connected ? modelData.name : I18n.tr("%1 (not connected)", modelData.name)
                                active: root.selected === index
                                onClicked: root.selected = index
                            }
                        }
                    }

                    // The selected monitor
                    GridLayout {
                        readonly property var m: root.monitors[root.selected] ?? null

                        visible: !!m
                        Layout.fillWidth: true
                        columns: 4
                        columnSpacing: 14
                        rowSpacing: 10

                        Label {
                            Layout.columnSpan: 4
                            Layout.fillWidth: true
                            text: parent.m?.desc ?? ""
                            color: Theme.subtext0
                        }

                        Label {
                            text: I18n.tr("On")
                        }
                        Switch {
                            checked: parent.m?.enabled ?? false
                            onToggled: root.change(root.selected, {
                                enabled: !parent.m.enabled
                            })
                        }
                        Label {
                            text: I18n.tr("Rotation")
                        }
                        Dropdown {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 100
                            model: root.rotations
                            current: parent.m?.transform ?? 0
                            onPicked: value => root.change(root.selected, {
                                    transform: value
                                })
                        }

                        Label {
                            text: I18n.tr("Mode")
                        }
                        Dropdown {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 100
                            model: parent.m?.modes ?? []
                            current: (parent.m?.modes ?? []).find(a => root.sameMode(a, parent.m.mode)) ?? null
                            onPicked: value => root.change(root.selected, {
                                    mode: value
                                })
                        }
                        Label {
                            text: I18n.tr("Scale")
                        }
                        Dropdown {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 100
                            model: root.scales.map(s => ({
                                        text: `${Math.round(s * 100)} %`,
                                        value: s
                                    }))
                            current: root.scales.find(s => Math.abs(s - (parent.m?.scale ?? 1)) < 0.01) ?? null
                            onPicked: value => root.change(root.selected, {
                                    scale: value
                                })
                        }

                        Label {
                            text: I18n.tr("Workspaces")
                        }
                        InputField {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 100
                            text: parent.m?.workspaces ?? ""
                            placeholder: "e.g. 1-9"
                            onTextChanged: if (parent.m && text !== parent.m.workspaces) {
                                root.change(root.selected, {
                                    workspaces: text
                                });
                            }
                        }
                        Label {
                            text: I18n.tr("Main monitor")
                        }
                        Switch {
                            checked: parent.m?.main ?? false
                            onToggled: {
                                // Only one is the main monitor
                                const on = !parent.m.main;
                                root.monitors = root.monitors.map((m, i) => Object.assign({}, m, {
                                        main: on && i === root.selected
                                    }));
                                root.dirty = true;
                            }
                        }

                        Label {
                            text: I18n.tr("Variable refresh")
                        }
                        // Off and locked where the monitor can't; one that's
                        // on can still be switched off
                        Switch {
                            checked: parent.m?.vrr ?? false
                            enabled: checked || root.supports(parent.m, "vrr")
                            onToggled: root.change(root.selected, {
                                vrr: !parent.m.vrr
                            })
                        }
                        Label {
                            text: I18n.tr("Wide colour / HDR")
                        }
                        Row {
                            spacing: 10

                            Switch {
                                checked: parent.parent.m?.wideColor ?? false
                                enabled: checked || root.supports(parent.parent.m, "wideColor")
                                onToggled: root.change(root.selected, {
                                    wideColor: !parent.parent.m.wideColor
                                })
                            }
                            Switch {
                                checked: parent.parent.m?.hdr ?? false
                                enabled: checked || root.supports(parent.parent.m, "hdr")
                                onToggled: root.change(root.selected, {
                                    hdr: !parent.parent.m.hdr
                                })
                            }
                        }

                        // What the monitor can't do, and a warning if one of
                        // those is on anyway
                        ColumnLayout {
                            id: unsupported

                            readonly property var featureNames: ({
                                    "vrr": I18n.tr("variable refresh"),
                                    "wideColor": I18n.tr("wide colour"),
                                    "hdr": "HDR"
                                })
                            readonly property var missing: {
                                const isMissing = ([feature]) => !root.supports(parent.m, feature);
                                return Object.entries(featureNames).filter(isMissing);
                            }
                            readonly property var stillOn: missing.filter(([f]) => parent.m?.[f])

                            // "a, b or c"
                            function list(items, last) {
                                const t = items.map(([, text]) => text);
                                return t.length > 1 ? `${t.slice(0, -1).join(", ")} ${last} ${t[t.length - 1]}` : t[0];
                            }

                            visible: missing.length > 0
                            Layout.columnSpan: 4
                            Layout.fillWidth: true
                            spacing: 8

                            Label {
                                Layout.fillWidth: true
                                wrapMode: Text.WordWrap
                                elide: Text.ElideNone
                                text: I18n.tr("This monitor doesn't support %1.", unsupported.list(unsupported.missing, I18n.tr("or")))
                                font.pixelSize: 11
                                color: Theme.subtext0
                            }

                            Rectangle {
                                visible: unsupported.stillOn.length > 0
                                Layout.fillWidth: true
                                implicitHeight: warning.implicitHeight + 16
                                radius: 8
                                color: Theme.alpha(Theme.yellow, 0.12)
                                border.width: 1
                                border.color: Theme.alpha(Theme.yellow, 0.5)

                                RowLayout {
                                    id: warning

                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 10
                                    spacing: 10

                                    Label {
                                        text: Theme.glyph(0xf0026) // 󰀦
                                        font.pixelSize: 16
                                        color: Theme.yellow
                                    }
                                    Label {
                                        Layout.fillWidth: true
                                        wrapMode: Text.WordWrap
                                        elide: Text.ElideNone
                                        text: {
                                            const on = unsupported.list(unsupported.stillOn, I18n.tr("and")) ?? "";
                                            const many = unsupported.stillOn.length > 1;
                                            const subject = on.charAt(0).toUpperCase() + on.slice(1);
                                            return I18n.tr(many ? "%1 are on, but won't work here. Switch them off." : "%1 is on, but won't work here. Switch it off.", subject);
                                        }
                                        color: Theme.yellow
                                    }
                                }
                            }
                        }
                    }

                    Item {
                        Layout.fillHeight: true
                    }
                }

                // Environment ----------------------------------------------------
                ColumnLayout {
                    visible: root.page === "env"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 8

                    SectionTitle {
                        text: I18n.tr("Environment variables — e.g. for graphics drivers")
                    }

                    Repeater {
                        model: root.env

                        delegate: RowLayout {
                            required property var modelData
                            required property int index

                            Layout.fillWidth: true
                            spacing: 8

                            InputField {
                                Layout.preferredWidth: 240
                                text: modelData[0]
                                placeholder: "NAME"
                                onTextChanged: if (text !== root.env[index][0]) {
                                    root.env[index][0] = text;
                                    root.dirty = true;
                                }
                            }
                            InputField {
                                Layout.fillWidth: true
                                text: modelData[1]
                                placeholder: "value"
                                onTextChanged: if (text !== root.env[index][1]) {
                                    root.env[index][1] = text;
                                    root.dirty = true;
                                }
                            }
                            IconButton {
                                glyph: Theme.glyph(0xf0156) // 󰅖
                                onClicked: {
                                    root.env = root.env.filter((_, i) => i !== index);
                                    root.dirty = true;
                                }
                            }
                        }
                    }

                    IconButton {
                        glyph: Theme.glyph(0xf0415) // 󰐕
                        text: I18n.tr("Add variable")
                        onClicked: root.env = [...root.env, ["", ""]]
                    }

                    Item {
                        Layout.fillHeight: true
                    }
                }

                // Autostart ------------------------------------------------------
                ColumnLayout {
                    visible: root.page === "autostart"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 8

                    SectionTitle {
                        text: I18n.tr("Programs started on this machine once you've unlocked — $HOME works")
                    }

                    Repeater {
                        model: root.autostart

                        delegate: RowLayout {
                            required property var modelData
                            required property int index

                            Layout.fillWidth: true
                            spacing: 8

                            InputField {
                                Layout.fillWidth: true
                                text: modelData
                                placeholder: "command"
                                onTextChanged: if (text !== root.autostart[index]) {
                                    root.autostart[index] = text;
                                    root.dirty = true;
                                }
                            }
                            IconButton {
                                glyph: Theme.glyph(0xf0156) // 󰅖
                                onClicked: {
                                    root.autostart = root.autostart.filter((_, i) => i !== index);
                                    root.dirty = true;
                                }
                            }
                        }
                    }

                    IconButton {
                        glyph: Theme.glyph(0xf0415) // 󰐕
                        text: I18n.tr("Add program")
                        onClicked: root.autostart = [...root.autostart, ""]
                    }

                    Item {
                        Layout.fillHeight: true
                    }
                }

                // Laptop & touch --------------------------------------------------
                ColumnLayout {
                    visible: root.page === "modes"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 10

                    SectionTitle {
                        text: I18n.tr("Modes — on by themselves where the hardware is there")
                    }

                    Repeater {
                        model: [
                            {
                                id: "laptop",
                                text: I18n.tr("Laptop"),
                                about: I18n.tr("Tap to click, swipe with three fingers between workspaces, keyboard backlight keys, the screen off with the lid closed while another monitor is connected, dimming when idle and suspending after 15 minutes on battery, the battery menu with power profiles and low battery warnings")
                            },
                            {
                                id: "touch",
                                text: I18n.tr("Touch"),
                                about: I18n.tr("A taller bar with bigger buttons, buttons for the launcher, the overview of the workspaces and the on-screen keyboard (which also shows by itself for text fields), swiping from the screen's edge between workspaces")
                            }
                        ]

                        delegate: RowLayout {
                            id: modeRow

                            required property var modelData
                            readonly property bool detected: Modes.detected[modelData.id] ?? false

                            Layout.fillWidth: true
                            spacing: 14

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 2

                                Label {
                                    text: modeRow.modelData.text
                                    font.bold: true
                                }
                                Label {
                                    Layout.fillWidth: true
                                    wrapMode: Text.WordWrap
                                    elide: Text.ElideNone
                                    text: modeRow.modelData.about
                                    font.pixelSize: 11
                                    color: Theme.subtext0
                                }
                            }
                            Dropdown {
                                Layout.preferredWidth: 190
                                Layout.alignment: Qt.AlignTop
                                model: [
                                    {
                                        text: I18n.tr(modeRow.detected ? "Auto (on here)" : "Auto (off here)"),
                                        value: "auto"
                                    },
                                    {
                                        text: I18n.tr("On"),
                                        value: true
                                    },
                                    {
                                        text: I18n.tr("Off"),
                                        value: false
                                    }
                                ]
                                current: root.modes[modeRow.modelData.id] ?? "auto"
                                onPicked: value => {
                                    const m = Object.assign({}, root.modes);
                                    if (value === "auto") {
                                        delete m[modeRow.modelData.id];
                                    } else {
                                        m[modeRow.modelData.id] = value;
                                    }
                                    root.modes = m;
                                    root.dirty = true;
                                }
                            }
                        }
                    }

                    Label {
                        Layout.fillWidth: true
                        Layout.topMargin: 6
                        wrapMode: Text.WordWrap
                        elide: Text.ElideNone
                        text: {
                            const laptop = Modes.laptop ? I18n.tr("on") : I18n.tr("off");
                            const touch = Modes.touch ? I18n.tr("on") : I18n.tr("off");
                            const after = I18n.tr("Saving applies them right away; the on-screen keyboard starts at the next login, or with its button in the bar.");
                            return I18n.tr("In effect now: laptop %1, touch %2. %3", laptop, touch, after);
                        }
                        color: Theme.subtext0
                    }

                    SectionTitle {
                        Layout.topMargin: 10
                        text: I18n.tr("Touchpad — every touchpad on this machine")
                    }

                    Repeater {
                        // def: what applies without a setting here (laptop
                        // mode turns on clickfinger_behavior, general.lua
                        // natural_scroll; Hyprland's defaults otherwise)
                        model: [
                            {
                                id: "clickfinger_behavior",
                                text: I18n.tr("Right click"),
                                about: I18n.tr("Pressing down in the bottom right corner (the middle: middle click), or anywhere with two fingers (three: middle click)"),
                                def: Modes.laptop,
                                on: I18n.tr("With two fingers"),
                                off: I18n.tr("In the corner")
                            },
                            {
                                id: "tap_to_click",
                                text: I18n.tr("Tap to click"),
                                about: I18n.tr("Two fingers right-click, three middle-click"),
                                def: true,
                                on: I18n.tr("On"),
                                off: I18n.tr("Off")
                            },
                            {
                                id: "natural_scroll",
                                text: I18n.tr("Natural scrolling"),
                                about: I18n.tr("The content follows the fingers, like on a phone"),
                                def: true,
                                on: I18n.tr("On"),
                                off: I18n.tr("Off")
                            },
                            {
                                id: "disable_while_typing",
                                text: I18n.tr("Off while typing"),
                                about: I18n.tr("For a moment after a key press, against touches with the palm"),
                                def: true,
                                on: I18n.tr("On"),
                                off: I18n.tr("Off")
                            }
                        ]

                        delegate: RowLayout {
                            id: touchpadRow

                            required property var modelData
                            // What the option is when it's left at its default
                            readonly property string defaultState: {
                                const state = modelData.def ? modelData.on : modelData.off;
                                // Lower case inside the sentence in English; German keeps its nouns' capitals
                                return I18n.language === "en" ? state.toLowerCase() : state;
                            }

                            Layout.fillWidth: true
                            spacing: 14

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 2

                                Label {
                                    text: touchpadRow.modelData.text
                                    font.bold: true
                                }
                                Label {
                                    Layout.fillWidth: true
                                    wrapMode: Text.WordWrap
                                    elide: Text.ElideNone
                                    text: touchpadRow.modelData.about
                                    font.pixelSize: 11
                                    color: Theme.subtext0
                                }
                            }
                            Dropdown {
                                Layout.preferredWidth: 190
                                Layout.alignment: Qt.AlignTop
                                model: [
                                    {
                                        text: I18n.tr("Default (%1)", touchpadRow.defaultState),
                                        value: "default"
                                    },
                                    {
                                        text: touchpadRow.modelData.on,
                                        value: true
                                    },
                                    {
                                        text: touchpadRow.modelData.off,
                                        value: false
                                    }
                                ]
                                current: root.touchpad[touchpadRow.modelData.id] ?? "default"
                                onPicked: value => {
                                    const t = Object.assign({}, root.touchpad);
                                    if (value === "default") {
                                        delete t[touchpadRow.modelData.id];
                                    } else {
                                        t[touchpadRow.modelData.id] = value;
                                    }
                                    root.touchpad = t;
                                    root.dirty = true;
                                }
                            }
                        }
                    }

                    // Scrolling speed: input:touchpad:scroll_factor, 1 by
                    // default; tried right away while dragging, the saved
                    // one comes back on closing without saving
                    RowLayout {
                        id: scrollRow

                        readonly property real factor: root.touchpad.scroll_factor ?? 1

                        Layout.fillWidth: true
                        spacing: 14

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            Label {
                                text: I18n.tr("Scrolling speed")
                                font.bold: true
                            }
                            Label {
                                Layout.fillWidth: true
                                wrapMode: Text.WordWrap
                                elide: Text.ElideNone
                                text: I18n.tr("How far pages move with two fingers; works while you drag")
                                font.pixelSize: 11
                                color: Theme.subtext0
                            }
                        }
                        Slider {
                            Layout.preferredWidth: 130
                            // 0.2 to 2
                            value: (scrollRow.factor - 0.2) / 1.8
                            onMoved: v => root.scrollFactor(Math.round((0.2 + v * 1.8) * 20) / 20)
                        }
                        Label {
                            Layout.preferredWidth: 40
                            horizontalAlignment: Text.AlignRight
                            text: `${Math.round(scrollRow.factor * 100)} %`
                        }
                        IconButton {
                            glyph: Theme.glyph(0xf0450) // 󰑐
                            visible: root.touchpad.scroll_factor !== undefined
                            onClicked: root.scrollFactor(null)
                        }
                    }

                    Item {
                        Layout.fillHeight: true
                    }
                }

                // Location ---------------------------------------------------------
                ColumnLayout {
                    visible: root.page === "location"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 10

                    SectionTitle {
                        text: I18n.tr("Location — for the weather and the night light's sunset and sunrise")
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Label {
                            Layout.fillWidth: true
                            // 󰍎
                            text: root.location ? `${Theme.glyph(0xf034e)}  ${root.location.name}` : I18n.tr("No location set")
                            color: root.location ? Theme.text : Theme.overlay0
                        }
                        IconButton {
                            visible: !!root.location
                            glyph: Theme.glyph(0xf0156) // 󰅖
                            text: I18n.tr("Clear")
                            onClicked: {
                                root.location = null;
                                root.dirty = true;
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        InputField {
                            id: city
                            Layout.fillWidth: true
                            placeholder: I18n.tr("Search a city")
                            onAccepted: if (text) {
                                root.searchLocation(text);
                            }
                        }
                        IconButton {
                            glyph: Theme.glyph(0xf0349) // 󰍉
                            text: I18n.tr("Search")
                            onClicked: if (city.text) {
                                root.searchLocation(city.text);
                            }
                        }
                    }

                    Repeater {
                        model: root.locationResults

                        delegate: Rectangle {
                            id: place

                            required property var modelData

                            Layout.fillWidth: true
                            Layout.preferredHeight: 28
                            radius: 8
                            color: placeMouse.containsMouse ? Theme.alpha(Theme.lavender, 0.14) : "transparent"

                            Label {
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                text: {
                                    const p = place.modelData;
                                    return [p.name, p.admin1, p.country].filter(x => x).join(", ");
                                }
                                color: placeMouse.containsMouse ? Theme.lavender : Theme.subtext1
                            }
                            MouseArea {
                                id: placeMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    // Last: emptying the results destroys this delegate
                                    const r = place.modelData;
                                    city.text = "";
                                    root.location = {
                                        name: [r.name, r.country].filter(x => x).join(", "),
                                        lat: r.latitude,
                                        lon: r.longitude
                                    };
                                    root.dirty = true;
                                    root.locationResults = [];
                                }
                            }
                        }
                    }

                    Label {
                        Layout.fillWidth: true
                        visible: !!root.locationError
                        text: root.locationError
                        color: Theme.red
                    }

                    Label {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        elide: Text.ElideNone
                        text: I18n.tr("The calendar's weather follows it unless it's set to its own place there. Without one, both use the calendar's place, and the night light runs from 19:00 to 07:00 if there is none either.")
                        color: Theme.subtext0
                    }

                    Item {
                        Layout.fillHeight: true
                    }
                }

                // Night light -------------------------------------------------------
                ColumnLayout {
                    visible: root.page === "night"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 10

                    SectionTitle {
                        text: I18n.tr("Night light — warmer colours at night")
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Label {
                            Layout.rightMargin: 4
                            text: I18n.tr("Turn on")
                        }
                        Repeater {
                            model: [["sun", I18n.tr("Sunset to sunrise")], ["times", I18n.tr("At set times")], ["off", I18n.tr("Only by hand")]]

                            delegate: IconButton {
                                required property var modelData

                                text: modelData[1]
                                active: root.nightLight.schedule === modelData[0]
                                onClicked: root.night({
                                    schedule: modelData[0]
                                })
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        visible: root.nightLight.schedule === "times"
                        spacing: 8

                        Label {
                            text: I18n.tr("From")
                        }
                        InputField {
                            Layout.preferredWidth: 64
                            text: root.nightLight.from
                            placeholder: "21:00"
                            border.color: {
                                if (!root.clockTime(text)) {
                                    return Theme.red;
                                }
                                if (focused) {
                                    return accent;
                                }
                                return Theme.surface1;
                            }
                            onTextChanged: if (root.clockTime(text) && root.clockTime(text) !== root.nightLight.from) {
                                root.night({
                                    from: root.clockTime(text)
                                });
                            }
                        }
                        Label {
                            text: "until"
                        }
                        InputField {
                            Layout.preferredWidth: 64
                            text: root.nightLight.until
                            placeholder: "07:00"
                            border.color: {
                                if (!root.clockTime(text)) {
                                    return Theme.red;
                                }
                                if (focused) {
                                    return accent;
                                }
                                return Theme.surface1;
                            }
                            onTextChanged: if (root.clockTime(text) && root.clockTime(text) !== root.nightLight.until) {
                                root.night({
                                    until: root.clockTime(text)
                                });
                            }
                        }
                        Item {
                            Layout.fillWidth: true
                        }
                    }

                    // Where sunset and sunrise come from, and today's times
                    // once night-light.py has them for the place shown
                    ColumnLayout {
                        Layout.fillWidth: true
                        visible: root.nightLight.schedule === "sun"
                        spacing: 6

                        readonly property var t: root.nightTimes
                        // The place night-light.py goes by once saved: this
                        // machine's, else the calendar's (only known from its state)
                        readonly property string calendarPlace: t?.placeFrom === "calendar" ? t.place : ""
                        readonly property string place: root.location?.name ?? calendarPlace
                        readonly property bool current: !!t && t.schedule === "sun" && !!place && t.place === place

                        Label {
                            Layout.fillWidth: true
                            wrapMode: Text.WordWrap
                            elide: Text.ElideNone
                            text: {
                                const where = parent.place;
                                if (!where) {
                                    return I18n.tr("No location is set, so it can't work out the sunset and sunrise: it turns on at 19:00 and off at 07:00. Set a location to follow the sun.");
                                }
                                let whose = I18n.tr("the calendar's weather location, as this computer has none (the Location page)");
                                if (root.location) {
                                    whose = I18n.tr("this computer's location (the Location page)");
                                }
                                return I18n.tr("It turns on at sunset and off at sunrise in %1, %2. They're worked out every day from the place's coordinates, so they move with the seasons.", where, whose);
                            }
                            color: Theme.subtext0
                        }
                        Label {
                            Layout.fillWidth: true
                            visible: !!parent.place
                            text: {
                                if (parent.current) {
                                    if (parent.t.from) {
                                        return I18n.tr("Today: on from %1 (sunset) until %2 (sunrise)", parent.t.from, parent.t.until);
                                    }
                                    if (parent.t.night) {
                                        return I18n.tr("Today: on all day, the sun doesn't rise");
                                    }
                                    return I18n.tr("Today: off all day, the sun doesn't set");
                                }
                                return I18n.tr("Today's times show here once it's saved.");
                            }
                            color: parent.current ? Theme.text : Theme.overlay1
                        }
                        IconButton {
                            glyph: Theme.glyph(0xf034e) // 󰍎
                            text: root.location ? I18n.tr("Change location") : I18n.tr("Set a location")
                            onClicked: root.page = "location"
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Label {
                            text: I18n.tr("Colour temperature")
                        }
                        NumberField {
                            Layout.preferredWidth: 64
                            value: root.nightLight.temperature
                            onEdited: v => {
                                if (v >= 1000 && v <= 6000) {
                                    root.night({
                                        temperature: Math.round(v)
                                    });
                                }
                            }
                        }
                        Label {
                            Layout.fillWidth: true
                            text: I18n.tr("K — lower is warmer, 1000 to 6000")
                            color: Theme.subtext0
                        }
                    }

                    Label {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        elide: Text.ElideNone
                        text: I18n.tr("The switch in the system menu turns it on or off by hand until the next sunset or sunrise (or set time). Only by hand: it never turns on by itself.")
                        color: Theme.subtext0
                    }

                    Item {
                        Layout.fillHeight: true
                    }
                }

                // Bar --------------------------------------------------------------
                ColumnLayout {
                    visible: root.page === "bar"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 10

                    SectionTitle {
                        text: I18n.tr("Bar")
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        Switch {
                            checked: root.bar.windowTitle
                            onToggled: {
                                root.bar = Object.assign({}, root.bar, {
                                    windowTitle: !root.bar.windowTitle
                                });
                                root.dirty = true;
                            }
                        }
                        Label {
                            Layout.fillWidth: true
                            text: I18n.tr("Show the focused window's title next to the workspaces")
                        }
                    }

                    Item {
                        Layout.fillHeight: true
                    }
                }

                // Devices --------------------------------------------------------
                ColumnLayout {
                    visible: root.page === "devices"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 8

                    SectionTitle {
                        text: I18n.tr("Device names — in the battery menu and its warnings")
                    }

                    Repeater {
                        model: root.deviceKeys

                        delegate: RowLayout {
                            id: deviceRow

                            required property string modelData
                            readonly property var device: root.deviceOf(modelData)
                            readonly property bool isPresent: device !== null

                            Layout.fillWidth: true
                            spacing: 8

                            Label {
                                Layout.preferredWidth: 18
                                horizontalAlignment: Text.AlignHCenter
                                text: Batteries.glyph(deviceRow.device?.kind ?? "device")
                                font.pixelSize: 15
                                color: deviceRow.isPresent ? Theme.overlay2 : Theme.surface2
                            }
                            InputField {
                                Layout.fillWidth: true
                                text: root.deviceNames[deviceRow.modelData] ?? ""
                                placeholder: deviceRow.device?.ownName ?? deviceRow.modelData
                                onTextChanged: root.nameDevice(deviceRow.modelData, text)
                            }
                            IconButton {
                                visible: !deviceRow.isPresent
                                glyph: Theme.glyph(0xf0156) // 󰅖
                                onClicked: root.forgetDevice(deviceRow.modelData)
                            }
                        }
                    }

                    Label {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        elide: Text.ElideNone
                        text: I18n.tr("Devices show up here while they report a battery. Without an entry, a device keeps its own name.")
                        color: Theme.subtext0
                    }

                    Item {
                        Layout.fillHeight: true
                    }
                }

                // Language -------------------------------------------------------
                ColumnLayout {
                    visible: root.page === "language"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 10

                    SectionTitle {
                        text: I18n.tr("Language — of the bar, the menus and their notifications")
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        Label {
                            Layout.fillWidth: true
                            text: I18n.tr("Language")
                        }
                        // Each language under its own name, so it's found in any of them
                        Dropdown {
                            Layout.preferredWidth: 190
                            model: [
                                {
                                    text: I18n.tr("System (%1)", root.languageNames[I18n.systemLanguage]),
                                    value: "system"
                                },
                                {
                                    text: root.languageNames.en,
                                    value: "en"
                                },
                                {
                                    text: root.languageNames.de,
                                    value: "de"
                                }
                            ]
                            current: root.language
                            onPicked: value => {
                                root.language = value;
                                root.dirty = true;
                            }
                        }
                    }

                    Label {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        elide: Text.ElideNone
                        text: I18n.tr("System follows the system's locale (LANG). Saving applies it right away.")
                        color: Theme.subtext0
                    }

                    Item {
                        Layout.fillHeight: true
                    }
                }

                // Warnings ---------------------------------------------------------
                ColumnLayout {
                    visible: root.page === "warnings"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 10

                    SectionTitle {
                        text: I18n.tr("Notifications when the system runs out of something — again after every unlock")
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Switch {
                            checked: root.warnings.memory.on
                            onToggled: root.warn("memory", {
                                on: !root.warnings.memory.on
                            })
                        }
                        Label {
                            text: I18n.tr("Memory: when less than")
                        }
                        NumberField {
                            value: root.warnings.memory.percent
                            onEdited: v => root.warn("memory", {
                                    percent: v
                                })
                        }
                        Label {
                            Layout.fillWidth: true
                            text: I18n.tr("% is free, or the system stalls reclaiming it")
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Switch {
                            checked: root.warnings.cpu.on
                            onToggled: root.warn("cpu", {
                                on: !root.warnings.cpu.on
                            })
                        }
                        Label {
                            text: I18n.tr("CPU: when programs wait for it more than")
                        }
                        NumberField {
                            value: root.warnings.cpu.percent
                            onEdited: v => root.warn("cpu", {
                                    percent: v
                                })
                        }
                        Label {
                            text: I18n.tr("% of the time, for")
                        }
                        NumberField {
                            value: root.warnings.cpu.minutes
                            onEdited: v => root.warn("cpu", {
                                    minutes: v
                                })
                        }
                        Label {
                            Layout.fillWidth: true
                            text: "min"
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Switch {
                            checked: root.warnings.disk.on
                            onToggled: root.warn("disk", {
                                on: !root.warnings.disk.on
                            })
                        }
                        Label {
                            Layout.fillWidth: true
                            text: I18n.tr("Disks (/ and the home folder's): when less is free than (the smaller of the two)")
                        }
                    }

                    Repeater {
                        model: root.warnings.disk.levels

                        delegate: RowLayout {
                            required property var modelData
                            required property int index

                            Layout.fillWidth: true
                            Layout.leftMargin: 46
                            spacing: 8

                            Label {
                                Layout.preferredWidth: 110
                                text: [I18n.tr("Warning"), I18n.tr("Second warning"), I18n.tr("Critical")][index] ?? ""
                                color: index === root.warnings.disk.levels.length - 1 ? Theme.red : Theme.text
                            }
                            NumberField {
                                value: modelData.percent
                                onEdited: v => root.warnDisk(index, {
                                        percent: v
                                    })
                            }
                            Label {
                                text: I18n.tr("% or")
                            }
                            NumberField {
                                value: modelData.gb
                                onEdited: v => root.warnDisk(index, {
                                        gb: v
                                    })
                            }
                            Label {
                                Layout.fillWidth: true
                                text: "GB"
                            }
                        }
                    }

                    Label {
                        Layout.fillWidth: true
                        Layout.topMargin: 6
                        wrapMode: Text.WordWrap
                        elide: Text.ElideNone
                        text: I18n.tr("Each warns once and again when it was fine for a while, or after the screen is unlocked. Saving applies right away.")
                        color: Theme.subtext0
                    }

                    IconButton {
                        glyph: Theme.glyph(0xf0450) // 󰑐
                        text: I18n.tr("Defaults")
                        onClicked: {
                            root.warnings = LocalSettings.withDefaults({});
                            root.dirty = true;
                        }
                    }

                    Item {
                        Layout.fillHeight: true
                    }
                }

                // Notifications ----------------------------------------------------
                ColumnLayout {
                    visible: root.page === "notifications"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 8

                    SectionTitle {
                        text: I18n.tr("Notifications to hide — the first rule that matches decides")
                    }

                    Repeater {
                        model: root.rules

                        delegate: RowLayout {
                            required property var modelData
                            required property int index

                            Layout.fillWidth: true
                            spacing: 8

                            InputField {
                                Layout.preferredWidth: 160
                                text: modelData.app
                                placeholder: I18n.tr("App (any)")
                                onTextChanged: if (text !== root.rules[index].app) {
                                    root.rules[index].app = text;
                                    root.dirty = true;
                                }
                            }
                            InputField {
                                Layout.fillWidth: true
                                text: modelData.text
                                placeholder: I18n.tr("Text contains (anything)")
                                onTextChanged: if (text !== root.rules[index].text) {
                                    root.rules[index].text = text;
                                    root.dirty = true;
                                }
                            }
                            Dropdown {
                                Layout.preferredWidth: 190
                                model: [
                                    {
                                        text: I18n.tr("Hide completely"),
                                        value: "hide"
                                    },
                                    {
                                        text: I18n.tr("Only in the center"),
                                        value: "center"
                                    },
                                    {
                                        text: I18n.tr("Only as a popup"),
                                        value: "popup"
                                    }
                                ]
                                current: modelData.action
                                onPicked: value => root.changeRule(index, {
                                        action: value
                                    })
                            }
                            IconButton {
                                glyph: Theme.glyph(0xf0156) // 󰅖
                                onClicked: {
                                    root.rules = root.rules.filter((_, i) => i !== index);
                                    root.dirty = true;
                                }
                            }
                        }
                    }

                    IconButton {
                        glyph: Theme.glyph(0xf0415) // 󰐕
                        text: I18n.tr("Add rule")
                        onClicked: root.rules = [...root.rules,
                            {
                                app: "",
                                text: "",
                                action: "hide"
                            }
                        ]
                    }

                    // The built-in rule, after the others
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.topMargin: 6
                        spacing: 14

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            Label {
                                text: I18n.tr("Track announcements of media players")
                                font.bold: true
                            }
                            Label {
                                Layout.fillWidth: true
                                wrapMode: Text.WordWrap
                                elide: Text.ElideNone
                                text: I18n.tr("What a music player (e.g. YouTube Music) sends about the track it starts: from the player's process and naming its current track. Unless a rule above matches.")
                                font.pixelSize: 11
                                color: Theme.subtext0
                            }
                        }
                        Dropdown {
                            Layout.preferredWidth: 190
                            Layout.alignment: Qt.AlignTop
                            model: [
                                {
                                    text: I18n.tr("Like any other"),
                                    value: ""
                                },
                                {
                                    text: I18n.tr("Hide completely"),
                                    value: "hide"
                                },
                                {
                                    text: I18n.tr("Only in the center"),
                                    value: "center"
                                },
                                {
                                    text: I18n.tr("Only as a popup"),
                                    value: "popup"
                                }
                            ]
                            current: root.trackAction
                            onPicked: value => {
                                root.trackAction = value;
                                root.dirty = true;
                            }
                        }
                    }

                    // A rule for an app that notified lately, in one click
                    Label {
                        visible: root.recentApps.length > 0
                        Layout.topMargin: 6
                        text: I18n.tr("From the notification history:")
                        color: Theme.subtext0
                    }
                    Flow {
                        visible: root.recentApps.length > 0
                        Layout.fillWidth: true
                        spacing: 6

                        Repeater {
                            model: root.recentApps

                            delegate: IconButton {
                                required property var modelData

                                glyph: Theme.glyph(0xf0415) // 󰐕
                                text: modelData
                                onClicked: {
                                    root.rules = [...root.rules,
                                        {
                                            app: modelData,
                                            text: "",
                                            action: "hide"
                                        }
                                    ];
                                    root.dirty = true;
                                }
                            }
                        }
                    }

                    Label {
                        Layout.fillWidth: true
                        Layout.topMargin: 6
                        wrapMode: Text.WordWrap
                        elide: Text.ElideNone
                        text: I18n.tr("App and text are parts of the app's name and of the title or body, case doesn't matter; an empty field matches every notification. \"Only in the center\" doesn't pop up, \"Only as a popup\" isn't kept in the center. Saving applies right away, to new notifications.")
                        color: Theme.subtext0
                    }

                    Item {
                        Layout.fillHeight: true
                    }
                }

                // Profile picture --------------------------------------------------
                ColumnLayout {
                    visible: root.page === "profile"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 10

                    SectionTitle {
                        text: I18n.tr("Profile picture — on the lock screen")
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 20

                        Rectangle {
                            implicitWidth: 128
                            implicitHeight: 128
                            radius: 8
                            color: Theme.surface0
                            border.width: 2
                            border.color: Theme.lavender

                            Image {
                                id: faceImage

                                anchors.fill: parent
                                anchors.margins: 2
                                // The query only makes it load the file again
                                source: `file://${root.home}/.face?${root.faceVersion}`
                                sourceSize: Qt.size(256, 256)
                                fillMode: Image.PreserveAspectCrop
                                cache: false
                                asynchronous: true
                            }
                            Label {
                                visible: faceImage.status !== Image.Ready
                                anchors.centerIn: parent
                                text: Theme.glyph(0xf0004) // 󰀄
                                font.pixelSize: 48
                                color: Theme.overlay1
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Label {
                                Layout.fillWidth: true
                                wrapMode: Text.WordWrap
                                elide: Text.ElideNone
                                text: I18n.tr("Any image: cropped to a square from its middle and made 512 pixels wide. The lock screen shows it round.")
                                color: Theme.subtext0
                            }
                            IconButton {
                                glyph: Theme.glyph(0xf02e9) // 󰋩
                                text: face.running ? I18n.tr("Choosing…") : I18n.tr("Choose picture…")
                                onClicked: if (!face.running) {
                                    root.status = "";
                                    face.running = true;
                                }
                            }
                        }
                    }

                    Item {
                        Layout.fillHeight: true
                    }
                }

                // Actions --------------------------------------------------------
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Label {
                        Layout.fillWidth: true
                        text: {
                            if (root.countdown > 0) {
                                return I18n.tr("Keep these display settings? Going back in %1 s", root.countdown);
                            }
                            const unsaved = root.dirty ? I18n.tr("Unsaved changes") : "";
                            return root.status || unsaved;
                        }
                        color: root.countdown > 0 ? Theme.peach : Theme.subtext0
                    }
                    IconButton {
                        visible: root.countdown > 0
                        text: I18n.tr("Keep")
                        accent: Theme.green
                        active: true
                        onClicked: root.keep()
                    }
                    IconButton {
                        visible: root.countdown > 0
                        text: I18n.tr("Go back")
                        onClicked: root.revert()
                    }
                    IconButton {
                        visible: root.countdown === 0 && root.page === "displays"
                        glyph: Theme.glyph(0xf0379)
                        text: I18n.tr("Apply")
                        onClicked: root.apply()
                    }
                    IconButton {
                        // The profile picture is changed right away
                        visible: root.countdown === 0 && root.page !== "profile"
                        glyph: Theme.glyph(0xf0193) // 󰆓
                        text: I18n.tr("Save")
                        accent: Theme.blue
                        active: root.dirty
                        onClicked: root.save()
                    }
                }
            }
        }
    }
}
