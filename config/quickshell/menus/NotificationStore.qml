import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import Quickshell.Services.Notifications
import Quickshell.Wayland

// The notification daemon's state (replaces dunst): receives notifications,
// keeps a history for the notification center (saved across restarts),
// and decides what pops up. The bar's bell reads it directly.
//
// Entries: { key, id, n (live Notification, or null after a restart), app,
// summary, body, icon, urgency (0 low, 1 normal, 2 critical), time (ms),
// pid (the sender's process, from the sender-pid hint libnotify sets),
// desktop (desktop entry id) }
//
// The rules from Machine Settings (LocalSettings.qml) hide notifications,
// keep them from popping up or out of the history. One of them is for a
// media player's notification about the track it plays (by default: it
// only pops up): its sender is the process behind an MPRIS player, and it
// names that player's current track.
Scope {
    id: root

    readonly property int historyLength: 50
    readonly property string historyPath: `${Quickshell.env("HOME")}/.cache/quickshell-notifications.json`

    property var entries: [] // newest first
    // What the notification center and the bell show: transient ones (the
    // transient hint, track announcements) only ever pop up
    readonly property var history: entries.filter(e => !e.transient)
    property var popups: [] // keys of entries popping up right now
    property bool dnd: false
    // When do not disturb ends by itself (ms since the epoch), 0 for not
    // until it's turned off; saved with it, so it survives a restart
    property real dndUntil: 0
    // "Until tomorrow" ends at this hour of the next morning
    readonly property int morningHour: 7
    readonly property real hour: 60 * 60 * 1000 // ms
    // The screen is shared (Privacy.qml): nothing pops up, like with do not
    // disturb, but without touching (and saving) the user's own setting
    property bool sharing: false
    readonly property bool silenced: dnd || sharing
    property int nextKey: 1
    // The popup being replied to (NotificationToast.qml): the popups take
    // the keyboard while it's typed; 0 for none
    property int replyingKey: 0

    // Icon for a notification: its image, the app icon (name or path), or
    // the icon of its desktop entry. Quickshell hands app icons over as
    // image://icon/<name or path>; paths are kept as file:// so the icon
    // still shows after a restart, names must exist in the icon theme.
    // A name Adwaita has a symbolic icon for ("phone", "dialog-error")
    // becomes that, in the card's colour; the desktop entry's icon is the
    // app's own and stays as it is.
    function iconFor(n) {
        const appIcons = [n.image, n.appIcon];
        const candidates = [...appIcons, DesktopEntries.byId(n.desktopEntry)?.icon];
        for (let i = 0; i < candidates.length; i++) {
            let c = candidates[i];
            if (!c) {
                continue;
            }
            if (c.startsWith("image://icon/")) {
                c = c.slice("image://icon/".length);
            }
            if (c.startsWith("/")) {
                return `file://${c}`;
            }
            if (c.includes("://")) {
                return c;
            }
            if (i < appIcons.length) {
                const tinted = tintedIcons.tinted(c, iconColor(urgencyLevel(n.urgency)));
                if (tinted) {
                    return tinted;
                }
            }
            const path = Quickshell.iconPath(c, true);
            if (path) {
                return path;
            }
        }
        return "";
    }

    // The colour of the cards' icon chip (NotificationCard.qml,
    // NotificationToast.qml)
    function iconColor(urgency) {
        return urgency === 2 ? Theme.red : Theme.lavender;
    }

    function entry(key) {
        return entries.find(e => e.key === key) ?? null;
    }

    // 0 low, 1 normal, 2 critical
    function urgencyLevel(urgency) {
        if (urgency === NotificationUrgency.Critical) {
            return 2;
        }
        if (urgency === NotificationUrgency.Low) {
            return 0;
        }
        return 1;
    }

    function add(n) {
        // An update of a notification that's already here (replaces_id)
        const old = entries.find(e => e.n === n);
        const e = {
            key: old?.key ?? nextKey++,
            id: n.id,
            n,
            app: n.appName || DesktopEntries.byId(n.desktopEntry)?.name || "",
            summary: n.summary,
            body: n.body,
            icon: iconFor(n),
            urgency: urgencyLevel(n.urgency),
            time: Date.now(),
            transient: n.transient,
            pid: Number(n.hints["sender-pid"] ?? 0),
            desktop: n.desktopEntry
        };
        // A rule of its own comes first, then the one for track announcements
        e.ruled = LocalSettings.notificationAction(e.app, e.desktop, e.summary, e.body);
        e.track = !e.ruled && !e.transient && !!LocalSettings.trackAction && isTrack(e);
        const action = e.ruled || (e.track ? LocalSettings.trackAction : "");
        if (action === "hide") {
            // Gone for the app too, as if it timed out
            if (old) {
                remove(old.key);
            } else {
                n.expire();
            }
            return;
        }
        if (action === "popup") {
            e.transient = true;
        }
        entries = [e, ...entries.filter(x => x.key !== e.key)].slice(0, historyLength);
        // The sender's window, for the popup: it may be new, and short-lived
        // senders (notify-send) are gone in a moment
        Windows.refresh();
        if (e.pid) {
            Windows.readAncestors(e.pid);
        }
        trackCheck.restart();
        if (!silenced && action !== "center" && !popups.includes(e.key)) {
            popups = [e.key, ...popups];
        }
        n.closed.connect(() => {
            // The app withdrew it (or it was dismissed): drop the live object
            const current = entry(e.key);
            if (current) {
                current.n = null;
            }
            closePopup(e.key);
        });
        changed();
    }

    function closePopup(key) {
        popups = popups.filter(k => k !== key);
        // Transient notifications don't stay in the history
        const e = entry(key);
        if (e?.transient) {
            remove(key);
        }
    }

    function closeAllPopups() {
        for (const key of popups.slice()) {
            closePopup(key);
        }
    }

    function remove(key) {
        const e = entry(key);
        e?.n?.dismiss();
        entries = entries.filter(x => x.key !== key);
        popups = popups.filter(k => k !== key);
        changed();
    }

    function clear() {
        for (const e of entries) {
            e.n?.dismiss();
        }
        entries = [];
        popups = [];
        changed();
    }

    // Track announcements -----------------------------------------------------

    // The process behind each MPRIS player: the owner of its D-Bus name
    property var playerPids: ({}) // dbusName → pid
    readonly property var playerNames: Mpris.players.values.map(p => p.dbusName)

    onPlayerNamesChanged: {
        playerPidsProc.command = ["sh", "-c", 'for n; do echo "$n $(busctl --user call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus GetConnectionUnixProcessID s "$n" | cut -d" " -f2)"; done', "sh", ...playerNames];
        playerPidsProc.running = true;
    }

    Process {
        id: playerPidsProc
        stdout: StdioCollector {
            onStreamFinished: {
                const pids = {};
                for (const line of text.split("\n")) {
                    const [name, pid] = line.split(" ");
                    if (name && parseInt(pid) > 0) {
                        pids[name] = parseInt(pid);
                    }
                }
                root.playerPids = pids;
            }
        }
    }

    function isTrack(e) {
        if (!e.pid) {
            return false;
        }
        const chain = Windows.readAncestors(e.pid);
        const mentions = p => [e.summary, e.body].some(t => (t ?? "").includes(p.trackTitle));
        const isOwnTrack = p => p.trackTitle && chain.includes(playerPids[p.dbusName]) && mentions(p);
        return Mpris.players.values.some(isOwnTrack);
    }

    // Players may update their track a moment after they notify, so new
    // entries are checked again shortly after they arrive. Popping up ones
    // stay until they close, unless they're hidden.
    Timer {
        id: trackCheck
        interval: 2000
        onTriggered: {
            const action = LocalSettings.trackAction;
            const isCandidate = e => !e.transient && !e.ruled && !e.track && Date.now() - e.time < 10000;
            for (const e of root.entries.filter(e => action && isCandidate(e) && root.isTrack(e))) {
                e.track = true;
                if (action === "hide") {
                    root.remove(e.key);
                } else if (action === "center") {
                    root.popups = root.popups.filter(k => k !== e.key);
                } else {
                    e.transient = true;
                    if (!root.popups.includes(e.key)) {
                        root.remove(e.key);
                    }
                }
            }
            root.entries = root.entries.slice(); // history follows
        }
    }

    // Do not disturb on or off; `until` (ms since the epoch) ends it by
    // itself, 0 keeps it on until it's turned off
    function setDnd(on, until) {
        dnd = on;
        dndUntil = on ? (until ?? 0) : 0;
        changed();
    }

    function hourFromNow() {
        return Date.now() + hour;
    }

    // The next morningHour o'clock: tomorrow's, or today's while it's still
    // night
    function nextMorning() {
        const morning = new Date();
        morning.setHours(morningHour, 0, 0, 0);
        if (morning.getTime() <= Date.now()) {
            morning.setDate(morning.getDate() + 1);
        }
        return morning.getTime();
    }

    function endDndIfDue() {
        const isTimed = dnd && dndUntil > 0;
        if (isTimed && Date.now() >= dndUntil) {
            setDnd(false);
        }
    }

    onSilencedChanged: {
        if (silenced) {
            popups = [];
        }
    }

    // Click on a notification: bring the app's window up and run its default
    // action if the app still listens (the app can't raise its own window:
    // Hyprland's focus_on_activate is off). Then it's done: it leaves the
    // history too.
    function activate(key) {
        const e = entry(key);
        if (!e) {
            return;
        }
        focusApp(e);
        e.n?.actions.find(a => a.identifier === "default")?.invoke();
        remove(key);
    }

    function invoke(key, identifier) {
        const e = entry(key);
        e?.n?.actions.find(a => a.identifier === identifier)?.invoke();
        remove(key);
    }

    // Answer an inline reply; like an action, the notification is done then
    function reply(key, text) {
        const e = entry(key);
        e?.n?.sendInlineReply(text);
        if (replyingKey === key) {
            replyingKey = 0;
        }
        remove(key);
    }

    // The window that sent it (Windows.qml), else one whose app id loosely
    // matches the app ("Thunderbird" matches "org.mozilla.Thunderbird")
    function focusApp(e) {
        const sender = (e.pid ? Windows.forPid(e.pid) : null) ?? Windows.forApp(e.desktop);
        if (sender?.wayland) {
            sender.wayland.activate();
            return;
        }
        const norm = s => (s ?? "").toLowerCase().replace(/[^a-z0-9]/g, "");
        const app = norm(e.app), desktop = norm(e.desktop);
        const window = ToplevelManager.toplevels.values.find(t => {
            const id = norm(t.appId), short = norm(t.appId.split(".").pop());
            const matchesDesktop = desktop && (id === desktop || id.includes(desktop));
            const matchesApp = app && (id.includes(app) || (short.length > 2 && app.includes(short)));
            return matchesDesktop || matchesApp;
        });
        window?.activate();
    }

    // History file ----------------------------------------------------------------

    // A theme icon saved before the symbolic ones were tinted gets tinted now
    function savedIcon(e) {
        const prefix = "image://icon/";
        if (!e.icon.startsWith(prefix)) {
            return e.icon;
        }
        return tintedIcons.tinted(e.icon.slice(prefix.length), iconColor(e.urgency)) || e.icon;
    }

    function changed() {
        saveTimer.restart();
    }

    FileView {
        id: historyFile
        path: root.historyPath
        blockLoading: true
        printErrors: false
        onLoaded: {
            try {
                const saved = JSON.parse(text());
                root.dnd = saved.dnd ?? false;
                root.dndUntil = saved.dndUntil ?? 0;
                // Ended while the daemon wasn't running: off right away
                Qt.callLater(root.endDndIfDue);
                root.entries = (saved.entries ?? []).map(e => Object.assign({}, e, {
                        key: root.nextKey++,
                        icon: root.savedIcon(e),
                        n: null
                    }));
            } catch (e) {}
        }
    }

    Timer {
        id: saveTimer
        interval: 500
        onTriggered: historyFile.setText(JSON.stringify({
            dnd: root.dnd,
            dndUntil: root.dndUntil,
            entries: root.entries.filter(e => !e.transient).map(e => ({
                        id: e.id,
                        app: e.app,
                        summary: e.n?.summary ?? e.summary,
                        body: e.n?.body ?? e.body,
                        // Image data doesn't survive a restart; theme icons and files do
                        icon: e.icon.startsWith("image://") && !e.icon.startsWith("image://icon/") ? "" : e.icon,
                        urgency: e.urgency,
                        time: e.time,
                        desktop: e.desktop
                    }))
        }))
    }

    // Ends a timed do not disturb. A check every so often against the clock
    // rather than one timer to the end: a timer doesn't count while the
    // machine sleeps, so after a suspend it would end too late.
    Timer {
        running: root.dnd && root.dndUntil > 0
        interval: 20 * 1000
        repeat: true
        triggeredOnStart: true
        onTriggered: root.endDndIfDue()
    }

    TintedIcons {
        id: tintedIcons
    }

    NotificationServer {
        keepOnReload: false
        bodySupported: true
        bodyMarkupSupported: true
        bodyHyperlinksSupported: true
        actionsSupported: true
        inlineReplySupported: true
        imageSupported: true
        persistenceSupported: true

        onNotification: n => {
            n.tracked = true;
            root.add(n);
        }
    }
}
