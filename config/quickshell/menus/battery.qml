// Software rendering: as fast to open, a fraction of the memory (see daemon.qml)
//@ pragma Env QT_QUICK_BACKEND=software
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower

// Battery menu for the bar's battery module. On a laptop: the charge, how
// long it lasts or until it's full (and at what time), the power it draws
// and its health, how long it has run since unplugged with an estimate at
// that pace or since plugged in with the pace of charging, and a button in
// the title for the history (battery-history.qml). Everywhere: the power
// profile (power-profiles-daemon, which system/setup.sh starts) and the
// batteries of wireless devices (keyboard, mouse, headset, ...;
// Batteries.qml) with how long each lasts at its pace since it was last
// charged and, for one asleep, how old its charge is, which are all a
// desktop shows. While it's open, Corsair's devices are asked more often.
Popup {
    id: popup

    name: "battery"
    cardWidth: 340

    readonly property var battery: UPower.displayDevice
    readonly property bool hasOwnBattery: battery?.isLaptopBattery ?? false
    readonly property real percent: Batteries.percent(battery)
    readonly property int batteryState: battery?.state ?? UPowerDeviceState.Unknown
    readonly property bool charging: batteryState === UPowerDeviceState.Charging
    readonly property bool full: {
        const isHeldFull = batteryState === UPowerDeviceState.PendingCharge && percent >= 95;
        return batteryState === UPowerDeviceState.FullyCharged || isHeldFull;
    }
    property bool profiles: false // power-profiles-daemon runs
    // For how old a device's charge is; ticks while open
    property real now: Date.now()

    readonly property var profileList: [
        {
            profile: PowerProfile.PowerSaver,
            text: I18n.tr("Power saver"),
            glyph: 0xf032a,
            accent: Theme.green
        // 󰌪
        },
        {
            profile: PowerProfile.Balanced,
            text: I18n.tr("Balanced"),
            glyph: 0xf05d1,
            accent: Theme.blue
        // 󰗑
        },
        {
            profile: PowerProfile.Performance,
            text: I18n.tr("Performance"),
            glyph: 0xf04c5,
            accent: Theme.peach
        } // 󰓅
    ]

    // Performance only where the machine has it
    function isProfileAvailable(p) {
        return p.profile !== PowerProfile.Performance || PowerProfiles.hasPerformanceProfile;
    }

    function chargingRows(s) {
        const rows = [];
        rows.push([I18n.tr("Charging"), I18n.tr("%1 · %2% gained", popup.duration(s.since), Math.max(0, Math.round(s.moved)))]);
        if (!s.pace) {
            const fullAt = popup.toFull > 0 ? `${popup.clock(popup.toFull)} (UPower)` : I18n.tr("Not enough data yet");
            rows.push([I18n.tr("Full at"), fullAt]);
            return rows;
        }
        rows.push([I18n.tr("Pace"), I18n.tr("%1% per hour", (s.pace * 3600).toFixed(0))]);
        // Full is in the summary; 80 % comes sooner, as charging slows down after it
        if (popup.percent < 80) {
            rows.push([I18n.tr("80% at"), I18n.tr("about %1", popup.clock((80 - popup.percent) / s.pace))]);
        }
        return rows;
    }

    function dischargingRows(s) {
        const rows = [];
        rows.push([I18n.tr("On battery"), I18n.tr("%1 · %2% used", popup.duration(s.since), Math.max(0, Math.round(s.moved)))]);
        if (!s.pace) {
            rows.push([I18n.tr("At this pace"), I18n.tr("Not enough data yet")]);
            return rows;
        }
        rows.push([I18n.tr("Pace"), I18n.tr("%1% per hour", (s.pace * 3600).toFixed(1))]);
        rows.push([I18n.tr("At this pace"), I18n.tr("%1 left", popup.duration(s.left))]);
        rows.push([I18n.tr("Full charge lasts"), I18n.tr("about %1", popup.duration(s.total))]);
        return rows;
    }

    // The rows under the summary, for charging or for the battery
    function statsRows() {
        const s = popup.stats;
        if (!s) {
            return [];
        }
        if (popup.discharging) {
            return dischargingRows(s);
        }
        return chargingRows(s);
    }

    // How long a wireless device lasts at the pace since it was last
    // charged, at the charge before's while there's too little of this one,
    // or at its last use's where that's faster (device-battery-log.py)
    function deviceEstimate(key) {
        const estimate = Batteries.estimates[key];
        if (!estimate) {
            return I18n.tr("Not enough data yet");
        }
        const left = I18n.tr("about %1 left", Batteries.duration(estimate.left));
        if (estimate.measured === "before") {
            return I18n.tr("%1 (at the last charge's pace)", left);
        }
        if (estimate.measured === "use") {
            return I18n.tr("%1 (at the last use's pace)", left);
        }
        const lasts = Batteries.duration(100 / estimate.pace);
        return I18n.tr("%1 · full lasts %2", left, lasts);
    }

    // How old a charge read from the device is, "" while it's current
    function age(updated) {
        const minutes = Math.floor((popup.now - updated) / 60000);
        if (!updated || minutes < 1) {
            return "";
        }
        if (minutes < 60) {
            return I18n.tr("%1 min ago", minutes);
        }
        return I18n.tr("%1 h %2 min ago", Math.floor(minutes / 60), minutes % 60);
    }

    // The line under a device's name: how long it lasts, how old the charge is
    function deviceDetails(device) {
        const details = [];
        if (device.isDraining) {
            details.push(deviceEstimate(device.key));
        }
        const old = age(device.updated);
        if (old !== "") {
            details.push(old);
        }
        return details.join(" · ");
    }

    // A device's charge, or only that it charges where its percentage would
    // be wrong
    function deviceCharge(device) {
        if (device.isFull) {
            return I18n.tr("Fully charged");
        }
        const bolt = Theme.glyph(0xf0e7);
        if (!device.isChargeKnown) {
            return `${I18n.tr("Charging")} ${bolt}`;
        }
        const percentText = `${Math.round(device.percent)}%`;
        if (device.isCharging) {
            return `${percentText} ${bolt}`;
        }
        return percentText;
    }

    function duration(seconds) {
        const h = Math.floor(seconds / 3600), m = Math.round(seconds % 3600 / 60);
        return h ? `${h} h ${m} min` : `${m} min`;
    }

    function clock(seconds) {
        return Qt.formatTime(new Date(Date.now() + seconds * 1000), "HH:mm");
    }

    // Until full: from the pace while charging when there's enough of it,
    // else UPower's timeToFull (charge left / charging power now)
    readonly property real toFull: stats?.toFull || (charging ? battery.timeToFull : 0)

    readonly property string summary: {
        if (full) {
            return I18n.tr("Fully charged");
        }
        if (charging) {
            return toFull > 0 ? I18n.tr("Full at %1 · in %2", clock(toFull), duration(toFull)) : I18n.tr("Charging");
        }
        if (batteryState === UPowerDeviceState.Discharging) {
            return battery.timeToEmpty > 0 ? I18n.tr("%1 left", duration(battery.timeToEmpty)) : I18n.tr("On battery");
        }
        return UPower.onBattery ? I18n.tr("On battery") : I18n.tr("Plugged in, not charging");
    }

    // Since unplugged or plugged in: UPower's charge history (one entry per
    // percent, kept across reboots) back to the last change between charging
    // and discharging. The pace leaves out gaps over 30 minutes (suspend), so
    // on battery it is percent per hour awake; unlike timeToEmpty (UPower:
    // energy now / power draw right now) it doesn't jump with every load
    // spike.
    readonly property var cell: UPower.devices.values.find(d => d.isLaptopBattery) ?? null
    readonly property bool discharging: batteryState === UPowerDeviceState.Discharging
    property var history: [] // [[time, percent, state]], newest first
    readonly property var stats: {
        const gap = 1800, now = Date.now() / 1000;
        let state = -1;
        if (discharging) {
            state = UPowerDeviceState.Discharging;
        } else if (charging) {
            state = UPowerDeviceState.Charging;
        }
        let i = 0;
        while (i < history.length && (history[i][2] === state || history[i][2] === UPowerDeviceState.Unknown)) {
            i++;
        }
        const run = history.slice(0, i).filter(e => e[2] === state);
        if (state < 0 || !run.length) {
            return null;
        }
        // Percent used (on battery) or gained (charging) in the time awake;
        // while charging only the last 15 minutes, as the pace changes with
        // the charge
        const sign = discharging ? 1 : -1;
        let awake = now - run[0][0] <= gap ? now - run[0][0] : 0;
        let moved = awake ? sign * (run[0][1] - percent) : 0;
        for (let j = 1; j < run.length && (discharging || now - run[j][0] <= 900); j++) {
            const dt = run[j - 1][0] - run[j][0];
            if (dt <= gap) {
                awake += dt;
                moved += sign * (run[j][1] - run[j - 1][1]);
            }
        }
        const pace = awake >= (discharging ? 600 : 300) && moved >= 2 ? moved / awake : 0; // percent per second
        return {
            since: now - run[run.length - 1][0],
            moved: sign * (run[run.length - 1][1] - percent),
            pace: pace,
            left: discharging && pace ? percent / pace : 0,
            total: discharging && pace ? 100 / pace : 0,
            toFull: !discharging && pace ? untilFull(pace) : 0
        };
    }

    // Charging slows down towards full (measured on this Surface Pro X:
    // 80-90 % at about 0.6 and 90-100 % at about 0.27 of the pace below 80 %),
    // so add up the time percent by percent from the pace now
    function chargeFactor(p) {
        if (p < 80) {
            return 1;
        }
        if (p < 90) {
            return 0.6;
        }
        return 0.27;
    }
    function untilFull(pace) {
        const base = pace / chargeFactor(percent);
        let seconds = 0;
        for (let p = Math.floor(percent); p < 100; p++) {
            seconds += 1 / (base * chargeFactor(p));
        }
        return seconds;
    }

    // UPower lists the history as recorded, newest first. Keep the entries
    // earlier than every newer one: after a boot the clock can run ahead
    // until NTP corrects it, and what it stamped then would count as later
    // (see battery-log.py)
    function inOrder(entries) {
        const kept = [];
        let earliestNewer = Infinity;
        for (const entry of entries) {
            if (entry[0] < earliestNewer) {
                kept.push(entry);
                earliestNewer = entry[0];
            }
        }
        return kept;
    }

    function loadHistory() {
        if (!cell || historyProc.running) {
            return;
        }
        const path = `/org/freedesktop/UPower/devices/battery_${cell.nativePath.replace(/[^A-Za-z0-9]/g, "_")}`;
        const call = ["call", "org.freedesktop.UPower", path, "org.freedesktop.UPower.Device", "GetHistory"];
        historyProc.command = ["busctl", "--system", "--json=short", ...call, "suu", "charge", "604800", "5000"];
        historyProc.running = true;
    }

    onCellChanged: loadHistory()
    onPercentChanged: loadHistory()
    Component.onCompleted: {
        loadHistory();
        Batteries.watching = true;
    }
    Component.onDestruction: Batteries.watching = false

    Timer {
        interval: 30000 // ms
        repeat: true
        running: true
        onTriggered: popup.now = Date.now()
    }

    Process {
        id: historyProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    popup.history = popup.inOrder(JSON.parse(text).data[0]);
                } catch (e) {
                    popup.history = [];
                }
            }
        }
    }

    Process {
        running: true
        command: ["systemctl", "is-active", "--quiet", "power-profiles-daemon"]
        onExited: code => popup.profiles = code === 0
    }

    Header {
        glyph: Theme.glyph(popup.charging ? 0xf0084 : 0xf0079) // 󰂄 / 󰁹
        accent: {
            if (popup.charging || popup.full) {
                return Theme.teal;
            }
            if (popup.hasOwnBattery) {
                return Batteries.chargeColor(popup.percent);
            }
            return Batteries.chargeColor(Batteries.lowestPercent);
        }
        title: popup.hasOwnBattery ? I18n.tr("Battery") : I18n.tr("Batteries")
        badge: {
            if (!popup.hasOwnBattery) {
                return "";
            }
            return UPower.onBattery ? I18n.tr("On battery") : I18n.tr("Plugged in");
        }
        badgeColor: UPower.onBattery ? Theme.yellow : Theme.teal

        // The history: charge, draw, times on battery, busiest apps
        IconButton {
            visible: popup.hasOwnBattery
            glyph: Theme.glyph(0xf0128) // 󰄨
            onClicked: {
                Menus.toggle("battery-history");
                popup.close();
            }
        }
    }

    // Charge
    ColumnLayout {
        Layout.fillWidth: true
        visible: popup.hasOwnBattery
        spacing: 8

        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            Label {
                text: `${Math.round(popup.percent)}%`
                font.pixelSize: 26
                font.bold: true
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1

                Label {
                    Layout.fillWidth: true
                    text: popup.summary
                    color: Theme.subtext1
                }
                Label {
                    Layout.fillWidth: true
                    visible: Math.abs(popup.battery?.changeRate ?? 0) > 0.1
                    text: I18n.tr(popup.charging ? "%1 W in" : "%1 W drawn", Math.abs(popup.battery?.changeRate ?? 0).toFixed(1))
                    font.pixelSize: 10
                    color: Theme.overlay1
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 8
            radius: 4
            color: Theme.surface0

            Rectangle {
                width: parent.width * Math.min(1, popup.percent / 100)
                height: parent.height
                radius: 4
                color: {
                    if (popup.charging || popup.full) {
                        return Theme.teal;
                    }
                    return Batteries.chargeColor(popup.percent);
                }

                Behavior on width {
                    NumberAnimation {
                        duration: 300
                        easing.type: Easing.OutCubic
                    }
                }
            }
        }

        Label {
            Layout.fillWidth: true
            // The display device has no health; the laptop's own battery does
            readonly property var cell: UPower.devices.values.find(d => d.isLaptopBattery && d.healthSupported) ?? null

            visible: !!cell
            text: cell ? I18n.tr("Health %1%", Math.round(cell.healthPercentage)) + (cell.model ? ` · ${cell.model}` : "") : ""
            font.pixelSize: 10
            color: Theme.overlay1
        }
    }

    // Since unplugged / plugged in
    ColumnLayout {
        Layout.fillWidth: true
        visible: popup.hasOwnBattery && !!popup.stats
        spacing: 6

        SectionTitle {
            text: popup.discharging ? I18n.tr("Since unplugged") : I18n.tr("Since plugged in")
        }

        Repeater {
            model: popup.statsRows()

            delegate: RowLayout {
                required property var modelData

                Layout.fillWidth: true
                spacing: 8

                Label {
                    Layout.fillWidth: true
                    text: modelData[0]
                    color: Theme.subtext1
                }
                Label {
                    text: modelData[1]
                }
            }
        }
    }

    // Power profile
    ColumnLayout {
        Layout.fillWidth: true
        visible: popup.profiles
        spacing: 8

        SectionTitle {
            text: I18n.tr("Power profile")
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            Repeater {
                model: popup.profileList.filter(p => popup.isProfileAvailable(p))

                delegate: Rectangle {
                    id: tile

                    required property var modelData
                    readonly property bool current: PowerProfiles.profile === modelData.profile

                    Layout.fillWidth: true
                    Layout.preferredHeight: Modes.touch ? 64 : 54
                    radius: 8
                    color: {
                        if (current) {
                            return Theme.alpha(modelData.accent, 0.2);
                        }
                        if (tileMouse.containsMouse) {
                            return Theme.surface1;
                        }
                        return Theme.surface0;
                    }
                    border.width: current ? 1 : 0
                    border.color: modelData.accent

                    Behavior on color {
                        ColorAnimation {
                            duration: 150
                        }
                    }

                    ColumnLayout {
                        anchors.centerIn: parent
                        spacing: 3

                        Label {
                            Layout.alignment: Qt.AlignHCenter
                            text: Theme.glyph(tile.modelData.glyph)
                            font.pixelSize: 16
                            color: tile.current ? tile.modelData.accent : Theme.overlay2
                        }
                        Label {
                            Layout.alignment: Qt.AlignHCenter
                            text: tile.modelData.text
                            font.pixelSize: 11
                            color: tile.current ? Theme.text : Theme.subtext0
                        }
                    }

                    MouseArea {
                        id: tileMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: PowerProfiles.profile = tile.modelData.profile
                    }
                }
            }
        }

        Label {
            Layout.fillWidth: true
            visible: PowerProfiles.degradationReason !== PerformanceDegradationReason.None
            text: {
                if (PowerProfiles.degradationReason === PerformanceDegradationReason.HighTemperature) {
                    return I18n.tr("Performance is held back: the laptop is too hot");
                }
                return I18n.tr("Performance is held back: the laptop is on a lap");
            }
            wrapMode: Text.WordWrap
            elide: Text.ElideNone
            font.pixelSize: 10
            color: Theme.yellow
        }
    }

    // Wireless devices' batteries
    ColumnLayout {
        Layout.fillWidth: true
        visible: Batteries.devices.length > 0
        spacing: 6

        SectionTitle {
            text: I18n.tr("Devices")
        }

        Repeater {
            model: Batteries.devices

            delegate: RowLayout {
                id: device

                required property var modelData
                readonly property real charge: modelData.percent
                readonly property bool charging: modelData.isCharging

                Layout.fillWidth: true
                spacing: 8

                Label {
                    Layout.preferredWidth: 18
                    horizontalAlignment: Text.AlignHCenter
                    text: Batteries.glyph(device.modelData.kind)
                    font.pixelSize: 15
                    color: Theme.overlay2
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1

                    Label {
                        Layout.fillWidth: true
                        text: device.modelData.name
                        color: Theme.subtext1
                    }
                    Label {
                        Layout.fillWidth: true
                        visible: text !== ""
                        text: popup.deviceDetails(device.modelData)
                        font.pixelSize: 10
                        color: Theme.overlay1
                    }
                }
                Label {
                    text: popup.deviceCharge(device.modelData)
                    color: device.charging ? Theme.teal : Batteries.chargeColor(device.charge)
                }
            }
        }
    }
}
