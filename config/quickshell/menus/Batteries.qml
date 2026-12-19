pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower

// The batteries of wireless devices besides the laptop's own: keyboards,
// mice, headsets and the like. UPower knows those their kernel drivers
// report (e.g. hid-logitech-hidpp), except while they charge
// (charging-batteries.py), corsair-battery.py Corsair's headsets and mice. Shared by the battery menu (battery.qml), its chip in the bar
// (Bar.qml) and the warnings (DeviceBatteryWatch.qml), which also logs
// them and fills in `estimates` (device-battery-log.py).
//
// Each entry of `devices` is { key, name, ownName, kind, percent,
// reportedPercent, isCharging, isFull, isChargeKnown, isDraining, updated }:
// `percent` is the charge really there where device-battery-log.py has a
// curve for the device and its state, `reportedPercent` what the device
// itself says;
// `key` names the device the same in
// every language, for the name given to it in Machine Settings
// (LocalSettings.deviceNames), else `name` is its `ownName`; `kind` picks
// its glyph ("mouse", "keyboard", ..., "device"); `isCharging` is also
// true when full on the cable (`isFull`); `isChargeKnown` is false while
// `percent` says nothing about the charge; `updated` is when the
// charge was last read (ms since the epoch), 0 where it's always current.
Singleton {
    id: root

    // Warnings and colors: at or below these, in percent
    readonly property int lowPercent: 15
    readonly property int criticalPercent: 5
    readonly property int fadingPercent: 30

    // Nerd Font glyphs by kind
    readonly property var kindGlyphs: ({
            mouse: 0xf037d // 󰍽
            ,
            keyboard: 0xf030c // 󰌌
            ,
            headset: 0xf02ce // 󰋎
            ,
            headphones: 0xf02cb // 󰋋
            ,
            speaker: 0xf04c3 // 󰓃
            ,
            gamepad: 0xf02b4 // 󰊴
            ,
            phone: 0xf03f2 // 󰏲
            ,
            tablet: 0xf04f6 // 󰓶
            ,
            device: 0xf00af // 󰂯
        })

    // Corsair's batteries change slowly, and each look asks the devices;
    // more often while the battery menu is open (`watching`)
    readonly property int corsairInterval: 120000 // ms
    readonly property int corsairWatchingInterval: 15000 // ms
    // A Corsair mouse asleep doesn't answer until it's moved: one that
    // doesn't answer stays listed with its last charge for this long
    readonly property int corsairKeep: 30 * 60 * 1000 // ms
    // Set by the battery menu while it's open
    property bool watching: false
    // Only reads sysfs; short, so a device unplugged from its cable doesn't
    // stay listed twice for long
    readonly property int chargingInterval: 30000 // ms

    readonly property var upowerDevices: UPower.devices.values.filter(isDeviceBattery)
    // As corsair-battery.py prints them, each with `seen`: when it last
    // answered (ms since the epoch)
    property var corsairDevices: []
    // As charging-batteries.py prints them
    property var chargingDevices: []
    // How long each draining device lasts, by key, as device-battery-log.py
    // prints them: { left, pace, measured }
    property var estimates: ({})
    // The charge really there of the devices with a curve, by key, as
    // device-battery-log.py prints them: { reported, state, left }
    property var charges: ({})

    readonly property var devices: {
        const all = [];
        for (const device of upowerDevices) {
            all.push(fromUPower(device));
        }
        for (const device of corsairDevices) {
            all.push(fromCorsair(device));
        }
        // Once unplugged, UPower lists it again before the next look here
        const listedKeys = all.map(device => device.key);
        for (const device of chargingDevices) {
            const entry = fromCharging(device);
            if (!listedKeys.includes(entry.key)) {
                all.push(entry);
            }
        }
        return all;
    }
    readonly property real lowestPercent: {
        const known = devices.filter(device => device.isChargeKnown);
        const charges = known.map(device => device.percent);
        return charges.length > 0 ? Math.min(...charges) : 100;
    }

    // UPower's percentage, which some versions give from 0 to 1, from 0 to 100
    function percent(device) {
        if (!device) {
            return 0;
        }
        if (device.percentage <= 1) {
            return device.percentage * 100;
        }
        return device.percentage;
    }

    // A device with a battery of its own: not the laptop's battery, not a
    // power supply, and one that reports a charge
    function isDeviceBattery(device) {
        if (device.isLaptopBattery) {
            return false;
        }
        if (!device.isPresent) {
            return false;
        }
        const isLinePower = device.type === UPowerDeviceType.LinePower;
        const isSystemBattery = device.type === UPowerDeviceType.Battery;
        if (isLinePower || isSystemBattery) {
            return false;
        }
        return device.percentage > 0;
    }

    function fromUPower(device) {
        const state = device.state;
        const isCharging = state === UPowerDeviceState.Charging || state === UPowerDeviceState.FullyCharged;
        const isDraining = state === UPowerDeviceState.Discharging;
        const key = upowerKey(device);
        const charge = chargeThere(key, percent(device), stateName(isCharging, isDraining));
        return {
            key: key,
            name: givenName(key, key),
            ownName: key,
            kind: upowerKind(device.type),
            percent: charge ?? percent(device),
            reportedPercent: percent(device),
            isCharging: isCharging,
            isFull: state === UPowerDeviceState.FullyCharged,
            isChargeKnown: true,
            isDraining: isDraining,
            updated: 0
        };
    }

    function fromCorsair(device) {
        const key = corsairKey(device);
        const ownName = corsairName(device);
        const isFull = device.state === "full";
        const isFilling = device.state === "charging";
        const isDraining = device.state === "discharging";
        const charge = chargeThere(key, device.percent, stateName(isFilling || isFull, isDraining));
        // Its charge follows the voltage, which the charging current raises:
        // it jumps by tens of percent as soon as the cable is in. A curve
        // for charging turns it into a charge again.
        const isMisleading = isFilling && device.kind === "mouse" && charge === null;
        return {
            key: key,
            name: givenName(key, ownName),
            ownName: ownName,
            kind: device.kind,
            percent: charge ?? device.percent,
            reportedPercent: device.percent,
            isCharging: isFilling || isFull,
            isFull: isFull,
            isChargeKnown: !isMisleading,
            isDraining: isDraining,
            updated: device.seen
        };
    }

    // Named as UPower names it, so its name stays the same once unplugged
    function fromCharging(device) {
        const key = chargingKey(device);
        const charge = chargeThere(key, device.percent, "charging");
        return {
            key: key,
            name: givenName(key, key),
            ownName: key,
            kind: device.kind,
            percent: charge ?? device.percent,
            reportedPercent: device.percent,
            isCharging: true,
            isFull: false,
            isChargeKnown: true,
            isDraining: false,
            updated: 0
        };
    }

    // The charge really there at the reported percent and state, null
    // where it isn't known for them: without a curve, and for a few
    // seconds after each change, until device-battery-log.py has run
    function chargeThere(key, reported, state) {
        const charge = charges[key];
        if (!charge) {
            return null;
        }
        if (charge.reported !== reported || charge.state !== state) {
            return null;
        }
        return charge.left;
    }

    // As logState() names it, before the entry exists
    function stateName(isCharging, isDraining) {
        if (isCharging) {
            return "charging";
        }
        if (isDraining) {
            return "draining";
        }
        return "unknown";
    }

    // The model, else the kind of device, as upowerKey() has it
    function chargingKey(device) {
        if (device.model !== "") {
            return device.model;
        }
        return device.kind.charAt(0).toUpperCase() + device.kind.slice(1);
    }

    // The name given in Machine Settings, else the device's own
    function givenName(key, ownName) {
        const given = LocalSettings.deviceNames[key] ?? "";
        if (given !== "") {
            return given;
        }
        return ownName;
    }

    // The model, else the kind of device ("Keyboard")
    function upowerKey(device) {
        if (device.model !== "") {
            return device.model;
        }
        return UPowerDeviceType.toString(device.type);
    }

    function upowerKind(type) {
        switch (type) {
        case UPowerDeviceType.Mouse:
            return "mouse";
        case UPowerDeviceType.Keyboard:
            return "keyboard";
        case UPowerDeviceType.Headset:
            return "headset";
        case UPowerDeviceType.Headphones:
            return "headphones";
        case UPowerDeviceType.Speakers:
            return "speaker";
        case UPowerDeviceType.GamingInput:
            return "gamepad";
        case UPowerDeviceType.Phone:
            return "phone";
        case UPowerDeviceType.Tablet:
            return "tablet";
        }
        return "device";
    }

    // A receiver that doesn't name its device has only its kind:
    // "Corsair mouse", the same in every language
    function corsairKey(device) {
        if (device.model !== "") {
            return device.model;
        }
        return `Corsair ${device.kind}`;
    }

    function corsairName(device) {
        if (device.model !== "") {
            return device.model;
        }
        if (device.kind === "headset") {
            return I18n.tr("Headset");
        }
        return I18n.tr("Mouse");
    }

    // For device-battery-log.py: "charging", "draining" or "unknown"
    function logState(device) {
        return stateName(device.isCharging, device.isDraining);
    }

    // Days and hours, or hours and minutes under a day
    function duration(seconds) {
        const days = Math.floor(seconds / 86400);
        const hours = Math.floor(seconds % 86400 / 3600);
        if (days > 0) {
            return I18n.tr("%1 d %2 h", days, hours);
        }
        const minutes = Math.round(seconds % 3600 / 60);
        if (hours > 0) {
            return `${hours} h ${minutes} min`;
        }
        return I18n.tr("%1 min", minutes);
    }

    // The devices that answered, and those that didn't but did within
    // corsairKeep
    function mergeCorsair(answered, now) {
        const merged = answered.map(device => Object.assign({}, device, {
                seen: now
            }));
        const answeredKeys = merged.map(corsairKey);
        for (const device of corsairDevices) {
            const hasAnswered = answeredKeys.includes(corsairKey(device));
            const isRecent = now - device.seen < corsairKeep;
            if (!hasAnswered && isRecent) {
                merged.push(device);
            }
        }
        return merged;
    }

    function glyph(kind) {
        const codePoint = kindGlyphs[kind] ?? kindGlyphs.device;
        return Theme.glyph(codePoint);
    }

    // Red when low, yellow when fading, green otherwise
    function chargeColor(charge) {
        if (charge <= lowPercent) {
            return Theme.red;
        }
        if (charge <= fadingPercent) {
            return Theme.yellow;
        }
        return Theme.green;
    }

    Process {
        id: corsairProbe

        command: [Quickshell.shellPath("corsair-battery.py")]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    root.corsairDevices = root.mergeCorsair(JSON.parse(text).devices, Date.now());
                } catch (error) {
                    // It printed why on stderr; keep the last answer
                    console.warn(`corsair-battery.py: ${error}`);
                }
            }
        }
    }

    // A look right away when the menu opens
    onWatchingChanged: {
        if (watching && !corsairProbe.running) {
            corsairProbe.running = true;
        }
    }

    Timer {
        interval: root.watching ? root.corsairWatchingInterval : root.corsairInterval
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: corsairProbe.running = true
    }

    Process {
        id: chargingProbe

        command: [Quickshell.shellPath("charging-batteries.py")]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    root.chargingDevices = JSON.parse(text).devices;
                } catch (error) {
                    console.warn(`charging-batteries.py: ${error}`);
                }
            }
        }
    }

    Timer {
        interval: root.chargingInterval
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: chargingProbe.running = true
    }

    // Once a UPower that shows charging devices itself is installed, a
    // reminder that charging-batteries.py can go (README, TODO); once a
    // session, as the shell restarts at each login
    property bool upowerFixedReminded: false

    Process {
        id: upowerFixedProbe

        command: [Quickshell.shellPath("charging-batteries.py"), "--upower-fixed"]
        onExited: code => {
            if (code !== 0 || root.upowerFixedReminded) {
                return;
            }
            root.upowerFixedReminded = true;
            upowerFixedReminder.running = true;
        }
    }

    Process {
        id: upowerFixedReminder

        command: ["notify-send", "-a", "Dotfiles", "UPower was updated", "charging-batteries.py can be removed (README, TODO)."]
    }

    Timer {
        interval: 6 * 60 * 60 * 1000 // ms; updates come rarely
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: upowerFixedProbe.running = true
    }
}
