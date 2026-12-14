pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Countdown timers, started from the launcher ("timer 10m Pizza",
// Launcher.qml) and shown as a countdown in the bar (Bar.qml). When one
// runs out, a sound plays and a notification stays until it's closed.
// They're saved in ~/.local/state, so they survive a restart of the
// daemon; one that ran out while the daemon wasn't running rings as soon
// as it's back.
Singleton {
    id: root

    readonly property string stateHome: Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state"
    readonly property string statePath: `${stateHome}/quickshell-timers.json`
    readonly property string sound: "/usr/share/sounds/freedesktop/stereo/alarm-clock-elapsed.oga"
    // The notification's icon: Adwaita's alarm clock is symbolic, drawn in a
    // dark grey that vanishes on the dark notification cards, and the daemon
    // renders in software, which can't tint it. So a copy in the red of
    // critical notifications goes to the cache at the start.
    readonly property string iconSource: "/usr/share/icons/Adwaita/symbolic/status/alarm-symbolic.svg"
    readonly property string iconSourceColor: "#2e3436"
    readonly property string cacheHome: Quickshell.env("XDG_CACHE_HOME") || Quickshell.env("HOME") + "/.cache"
    readonly property string iconPath: `${cacheHome}/quickshell-timer-alarm.svg`
    // Until the copy is written, the theme's grey icon
    property string icon: "alarm-symbolic"
    readonly property int secondsPerMinute: 60
    readonly property int secondsPerHour: 3600
    // Units in English and German, the longer spellings first, so "min"
    // isn't read as "m" followed by "in"
    readonly property var unitSeconds: ({
            hours: 3600,
            hour: 3600,
            stunden: 3600,
            stunde: 3600,
            std: 3600,
            h: 3600,
            minutes: 60,
            minute: 60,
            minuten: 60,
            min: 60,
            m: 60,
            seconds: 1,
            second: 1,
            sekunden: 1,
            sekunde: 1,
            sec: 1,
            sek: 1,
            s: 1
        })
    // One amount with an optional unit: "10m", "1h", "90 s", "10" (minutes).
    // Neither may run on into letters, so "10 Pizza" is 10 minutes named
    // "Pizza", not "10 P…"; the next amount may follow right away ("1h30m").
    readonly property var amountPattern: {
        const units = Object.keys(unitSeconds).join("|");
        return new RegExp(`\\s*(\\d+)(?!\\d)(?:\\s*(${units})(?![a-z]))?(?![a-z])`, "iy");
    }

    // The running timers, the one that ends first first:
    // [{ id, label, seconds, end }], end in ms since the epoch
    property var timers: []
    property real now: Date.now()
    readonly property var next: timers.length > 0 ? timers[0] : null

    // The bar's countdown was clicked: the launcher lists the timers
    signal listRequested

    // "1h30m Tea" → { seconds: 5400, label: "Tea" }; null without a duration
    function parse(text) {
        const pattern = new RegExp(amountPattern.source, amountPattern.flags);
        let seconds = 0;
        let rest = text;
        let match = pattern.exec(text);
        while (match !== null) {
            seconds += amountSeconds(match);
            rest = text.slice(pattern.lastIndex);
            match = pattern.exec(text);
        }
        if (seconds === 0) {
            return null;
        }
        return {
            seconds: seconds,
            label: rest.trim()
        };
    }

    function amountSeconds(match) {
        const amount = parseInt(match[1]);
        const unit = (match[2] ?? "min").toLowerCase();
        return amount * unitSeconds[unit];
    }

    function start(seconds, label) {
        const timer = {
            id: `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`,
            label: label,
            seconds: seconds,
            end: Date.now() + seconds * 1000
        };
        setTimers(timers.concat([timer]));
    }

    function cancel(id) {
        setTimers(timers.filter(timer => timer.id !== id));
    }

    function setTimers(list) {
        const sorted = list.slice().sort((a, b) => a.end - b.end);
        timers = sorted;
        now = Date.now();
        store.setText(JSON.stringify(sorted));
    }

    function secondsLeft(timer) {
        return Math.max(0, Math.ceil((timer.end - now) / 1000));
    }

    // 42 → "0:42", 3765 → "1:02:45"
    function clock(seconds) {
        const hours = Math.floor(seconds / secondsPerHour);
        const minutes = Math.floor(seconds / secondsPerMinute) % secondsPerMinute;
        const secondsText = String(seconds % secondsPerMinute).padStart(2, "0");
        if (hours > 0) {
            const minutesText = String(minutes).padStart(2, "0");
            return `${hours}:${minutesText}:${secondsText}`;
        }
        return `${minutes}:${secondsText}`;
    }

    // 5400 → "1 h 30 min", 90 → "1 min 30 s"
    function describe(seconds) {
        const hours = Math.floor(seconds / secondsPerHour);
        const minutes = Math.floor(seconds / secondsPerMinute) % secondsPerMinute;
        const rest = seconds % secondsPerMinute;
        const parts = [];
        if (hours > 0) {
            parts.push(I18n.tr("%1 h", hours));
        }
        if (minutes > 0) {
            parts.push(I18n.tr("%1 min", minutes));
        }
        if (rest > 0) {
            parts.push(I18n.tr("%1 s", rest));
        }
        return parts.join(" ");
    }

    function ringDue() {
        now = Date.now();
        const due = timers.filter(timer => timer.end <= now);
        if (due.length === 0) {
            return;
        }
        due.forEach(timer => ring(timer));
        setTimers(timers.filter(timer => timer.end > now));
    }

    function ring(timer) {
        const title = timer.label !== "" ? timer.label : I18n.tr("Timer");
        const duration = describe(timer.seconds);
        const lateBy = now - timer.end;
        const wasLate = lateBy > 60 * 1000;
        let body = I18n.tr("The %1 timer is up.", duration);
        if (wasLate) {
            const endTime = Qt.formatTime(new Date(timer.end), "HH:mm");
            body = I18n.tr("The %1 timer ran out at %2, while the shell wasn't running.", duration, endTime);
        }
        Quickshell.execDetached(["notify-send", "-a", I18n.tr("Timer"), "-u", "critical", "-i", icon, title, body]);
        Quickshell.execDetached(["pw-play", sound]);
    }

    FileView {
        id: store

        path: root.statePath
        blockLoading: true
        printErrors: false
        onLoaded: {
            let saved = [];
            try {
                saved = JSON.parse(text());
            } catch (error) {
                console.warn(`${root.statePath}: not JSON, no timers restored`);
                return;
            }
            root.timers = saved;
            root.ringDue();
        }
    }

    FileView {
        path: root.iconSource
        printErrors: false
        onLoaded: tintedIcon.setText(text().split(root.iconSourceColor).join(Theme.red.toString()))
    }

    FileView {
        id: tintedIcon

        path: root.iconPath
        printErrors: false
        onSaved: root.icon = root.iconPath
    }

    Timer {
        running: root.timers.length > 0
        interval: 1000
        repeat: true
        onTriggered: root.ringDue()
    }
}
