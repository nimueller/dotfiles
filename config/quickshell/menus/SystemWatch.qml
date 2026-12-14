import QtQuick
import Quickshell
import Quickshell.Io

// Warns with a notification when the system is in trouble, part of
// daemon.qml; checks every 15 seconds:
//  - Memory: little left (MemAvailable) or the kernel is busy reclaiming
//    (memory pressure, /proc/pressure/memory), critical. Names the program
//    with the most memory (all its processes together).
//  - CPU: tasks have waited for a CPU most of the last minute (CPU pressure,
//    /proc/pressure/cpu), for a while; a busy CPU alone doesn't count.
//    Names the busiest program.
//  - Disks: little space left on / or on the one with the home folder (if
//    that's another partition), two warnings and then a critical one each.
//  - Services: a system or user unit has failed (systemctl --failed); each
//    once, until it has run fine again. "Show" opens its log.
// The limits come from Machine Settings (LocalSettings.qml). Each warns
// once, then again only after it has been fine for a while, or after the
// screen is unlocked (at login too): nothing shows while it's locked, and
// what's still wrong then shows again, replacing its earlier notification.
// "Show" opens btop, or gdu/ncdu (Files without them) on the disk, or the
// failed units' journal.
Scope {
    id: root

    readonly property real gib: 1073741824
    readonly property var limits: LocalSettings.warnings
    readonly property string btop: "kitty --class btop -e btop"

    property bool locked: false
    property bool memoryAlert: false
    property real cpuSince: 0 // since when the CPU's pressure is high (ms)
    property bool cpuAlert: false
    property var diskLevels: ({}) // mount point → 0 fine, else the level (1..) warned about
    property var diskNotes: ({}) // mount point → Alert
    // Failed units told about, as "system <unit>" or "user <unit>"
    property var failedUnits: []

    // New limits count from scratch
    property string limitsText: ""
    Component.onCompleted: limitsText = JSON.stringify(limits)
    onLimitsChanged: {
        const text = JSON.stringify(limits);
        if (text !== limitsText) {
            reset();
        }
        limitsText = text;
    }

    function reset() {
        memoryAlert = false;
        cpuAlert = false;
        diskLevels = {};
        failedUnits = [];
    }

    // Free bytes below which a disk this size is at a level (1..)
    function diskLimit(level, size) {
        const l = limits.disk.levels[level - 1];
        return Math.min(l.percent / 100 * size, l.gb * gib);
    }

    function shellQuote(s) {
        return `'${String(s).replace(/'/g, "'\\''")}'`;
    }

    function size(bytes) {
        return bytes >= 10 * gib ? `${Math.round(bytes / gib)} GB` : `${(bytes / gib).toFixed(1)} GB`;
    }

    // One notification each, replaced when it warns again while still open
    component Alert: Process {
        id: alert

        property int nid: 0
        property string show: ""
        property bool restart: false

        // body, then the output of the top command, which only runs when it warns
        function send(urgency, icon, summary, body, top, show) {
            this.show = show;
            const script = `top=$(sh -c "$5" 2>/dev/null)
exec notify-send -p -r "$6" -a System -u "$1" -i "$2" -A "show=$7" -- "$3" "$4$top"`;

            command = ["sh", "-c", script, "sh", urgency, icon, summary, body, top, String(nid), I18n.tr("Show")];
            // The one waiting for the earlier notification goes first
            if (running) {
                restart = true;
                running = false;
            } else {
                running = true;
            }
        }

        // The notification's id right away, then the action once it's closed
        stdout: SplitParser {
            onRead: line => {
                if (/^\d+$/.test(line)) {
                    alert.nid = Number(line);
                } else if (line === "show") {
                    Quickshell.execDetached(["sh", "-c", alert.show]);
                }
            }
        }
        onExited: {
            if (restart) {
                restart = false;
                running = true;
            } else {
                nid = 0; // closed
            }
        }
    }

    Alert {
        id: memoryNote
    }
    Alert {
        id: cpuNote
    }
    Component {
        id: diskNote

        Alert {}
    }
    Alert {
        id: unitsNote
    }

    // A failed service: critical and red, like a timer that ran out
    TintedIcon {
        id: errorIcon

        name: "status/dialog-error-symbolic"
        color: Theme.red
    }

    function check(text) {
        const v = {};
        const disks = [];
        const units = [];
        for (const line of text.trim().split("\n")) {
            const f = line.trim().split(/\s+/);
            if (f[0] === "failed") {
                units.push(`${f[1]} ${f[2]}`);
            } else if (f[0] === "disk") {
                disks.push({
                    free: Number(f[1]),
                    total: Number(f[2]),
                    target: f.slice(3).join(" ")
                });
            } else {
                v[f[0].replace(/:$/, "")] = f.slice(1).map(Number);
            }
        }
        // Wait for the unlock, and then tell again what's still wrong
        const wasLocked = locked;
        locked = "locked" in v;
        if (locked) {
            return;
        }
        if (wasLocked) {
            reset();
        }
        if (!v.MemTotal) {
            return;
        }

        const available = v.MemAvailable[0] / v.MemTotal[0];
        const stalled = v.memory?.[0] ?? 0;
        if (!limits.memory.on) {
            memoryAlert = false;
        } else if (!memoryAlert && (available < limits.memory.percent / 100 || stalled >= 10)) {
            memoryAlert = true;
            const available = I18n.tr("%1 of %2", size(v.MemAvailable[0] * 1024), size(v.MemTotal[0] * 1024));
            const body = I18n.tr("%1 left, the system may freeze. Most memory: ", available);
            // The process name with the most memory, all its processes together
            const top = `ps -eo rss=,comm= | awk '{r=$1; $1=""; m[substr($0,2)]+=r} END {for (c in m) print m[c], c}' | sort -rn | awk '{r=$1; $1=""; printf "%s (%.1f GB)", substr($0,2), r/1048576; exit}'`;
            memoryNote.send("critical", "dialog-warning", I18n.tr("Memory is almost full"), body, top, btop);
        } else if (memoryAlert && available > 2 * limits.memory.percent / 100 && stalled < 2) {
            memoryAlert = false;
        }

        const cpu = v.cpu?.[0] ?? 0;
        if (cpu < limits.cpu.percent) {
            cpuSince = 0;
        } else if (!cpuSince) {
            cpuSince = Date.now();
        }
        if (!limits.cpu.on) {
            cpuAlert = false;
        } else if (!cpuAlert && cpuSince && Date.now() - cpuSince >= limits.cpu.minutes * 60000) {
            cpuAlert = true;
            const body = I18n.tr("Programs have waited for the CPU %1 % of the last minute. Busiest: ", Math.round(cpu));
            // The busiest process, from top's second sample
            const top = `LC_ALL=C top -b -n 2 -d 1 -o %CPU -w 512 | awk '/^ *PID/ {n++; next} n == 2 && NF {c=$12; for (i=13; i<=NF; i++) c=c" "$i; print c" ("int($9)" %)"; exit}'`;
            cpuNote.send("normal", "dialog-warning", I18n.tr("The system is overloaded"), body, top, btop);
        } else if (cpuAlert && cpu < limits.cpu.percent / 2) {
            cpuAlert = false;
        }

        for (const d of disks) {
            checkDisk(d.target, d.free, d.total);
        }
        checkUnits(units);
    }

    // Tells about units that failed since the last check; one that runs
    // fine again drops out, so it tells again when it fails again
    function checkUnits(units) {
        const fresh = units.filter(unit => !failedUnits.includes(unit));
        failedUnits = units;
        if (fresh.length === 0) {
            return;
        }
        const names = fresh.map(unit => unit.split(" ")[1]);
        let summary = I18n.tr("%1 services have failed", fresh.length);
        if (fresh.length === 1) {
            summary = I18n.tr("A service has failed");
        }
        const body = names.join(", ");
        unitsNote.send("critical", errorIcon.icon, summary, body, "", journalCommand(fresh));
    }

    // kitty with the journal of these units since boot, the system's first
    function journalCommand(units) {
        const scopes = [
            {
                name: "system",
                option: ""
            },
            {
                name: "user",
                option: " --user"
            }
        ];
        const commands = [];
        for (const scope of scopes) {
            const ofScope = units.filter(unit => unit.startsWith(`${scope.name} `));
            if (ofScope.length > 0) {
                const unitOptions = ofScope.map(unit => `-u ${shellQuote(unit.split(" ")[1])}`).join(" ");
                commands.push(`journalctl${scope.option} -b -e ${unitOptions}`);
            }
        }
        return `kitty --class journal -e sh -c ${shellQuote(commands.join("; "))}`;
    }

    function checkDisk(target, free, total) {
        const levels = limits.disk.levels.length;
        const warned = diskLevels[target] ?? 0;
        let level = 0;
        for (let i = levels; i > 0 && !level; i--) {
            if (free < diskLimit(i, total)) {
                level = i;
            }
        }
        if (!limits.disk.on) {
            level = 0;
        } else if (level > warned) {
            const critical = level === levels;
            const isSystem = target === "/";
            let summary = isSystem ? I18n.tr("The system disk is filling up") : I18n.tr("The home disk is filling up");
            if (critical) {
                summary = isSystem ? I18n.tr("The system disk is full") : I18n.tr("The home disk is full");
            } else if (level > 1) {
                summary = isSystem ? I18n.tr("The system disk is almost full") : I18n.tr("The home disk is almost full");
            }
            const dir = shellQuote(target);
            if (!diskNotes[target]) {
                diskNotes[target] = diskNote.createObject(root);
            }
            const urgency = critical ? "critical" : "normal";
            const body = I18n.tr("%1 (%2 %) free on %3.", size(free), Math.round(100 * free / total), target);
            // A disk usage tool where there is one, else the folder in Files
            const openUsage = `for t in gdu ncdu; do command -v $t >/dev/null && exec kitty --class disk-usage -e $t -x ${dir}; done; exec nautilus ${dir}`;
            diskNotes[target].send(urgency, "drive-harddisk", summary, body, "", openUsage);
        } else if (level < warned && free <= diskLimit(warned, total) + 2 * gib) {
            // Fine again only with a margin, so a disk at the limit warns once
            level = warned;
        }
        diskLevels = Object.assign({}, diskLevels, {
            [target]: level
        });
    }

    // MemTotal/MemAvailable in kB, the pressures' avg10 (memory, full) and
    // avg60 (cpu, some) in %, the free and total bytes and mount point of /
    // and of the home folder's partition (once if it's the same), the failed
    // system and user units ("failed system <unit>"), and whether the lock
    // screen is up
    Process {
        id: probe

        command: ["sh", "-c", `grep -E '^(MemTotal|MemAvailable):' /proc/meminfo
sed -n 's/^full avg10=\\([0-9.]*\\).*/memory \\1/p' /proc/pressure/memory 2>/dev/null
sed -n 's/^some avg10=[0-9.]* avg60=\\([0-9.]*\\).*/cpu \\1/p' /proc/pressure/cpu 2>/dev/null
df -B1 --output=source,avail,size,target / "$HOME" | tail -n +2 | awk '!seen[$1]++ {$1 = "disk"; print}'
systemctl list-units --state=failed --plain --no-legend --no-pager | awk '{print "failed system", $1}'
systemctl --user list-units --state=failed --plain --no-legend --no-pager | awk '{print "failed user", $1}'
pgrep -xu "$(id -u)" hyprlock >/dev/null && echo locked`]
        stdout: StdioCollector {
            onStreamFinished: root.check(text)
        }
    }

    // More often while locked, to tell right after the unlock
    Timer {
        interval: root.locked ? 2000 : 15000
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: probe.running = true
    }
}
