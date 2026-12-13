#!/usr/bin/env bash
# Open a menu, or close it if it's already open.
#   toggle.sh <menu>
#       audio, battery, battery-history, bluetooth, calendar, cleanup, disks,
#       kdeconnect, keybinds, network, notifications, overview, power, scan,
#       settings, system, window, launcher or clipboard
#   toggle.sh daemon|overview --start|--restart
#       start a resident process (Hyprland), or restart it to apply changes;
#       the daemon through systemd (quickshell-daemon.service)
# All of them are part of the resident daemon.qml, so they open without
# starting quickshell. The menus (<menu>.qml) are only created while open
# (Menus.qml); the launcher, the clipboard history and the notification
# center stay loaded.
dir=$(dirname "$(readlink -f "$0")")
usage="usage: toggle.sh <menu> | toggle.sh daemon|overview --start|--restart"
menu=${1:?$usage}
option=${2:-}
# How long an old instance gets to end before it's killed: two seconds
stop_tries=20
stop_wait=0.1
kill_wait=0.2

fail_usage() {
    echo "$usage" >&2
    exit 1
}

# From qs: an instance's command line is just /usr/bin/quickshell. Without a
# running instance qs complains, and there's nothing to list.
instance_pids() {
    local qml=$1
    qs list -p "$qml" 2>/dev/null | awk '/Process ID:/ { print $3 }'
}

is_any_alive() {
    local pid
    for pid in "$@"; do
        if kill -0 "$pid" 2>/dev/null; then
            return 0
        fi
    done
    return 1
}

# The new instance (-n) won't start while the old one is still there, and a
# stuck one mustn't block it
stop_instance() {
    local qml=$1 pids
    mapfile -t pids < <(instance_pids "$qml")
    qs kill -p "$qml" >/dev/null 2>&1
    for _ in $(seq "$stop_tries"); do
        if ! is_any_alive "${pids[@]}"; then
            return 0
        fi
        sleep "$stop_wait"
    done
    if is_any_alive "${pids[@]}"; then
        kill -9 "${pids[@]}" 2>/dev/null
        sleep "$kill_wait"
    fi
}

# The daemon only ever runs as quickshell-daemon.service (home-manager/desktop):
# D-Bus activation starts it, too, when a notification comes before Hyprland's
# start, and systemd makes starts at the same time one. qs -n doesn't: an
# instance only counts once it's registered, a second or so after its start,
# and both came up as two bars.
run_daemon() {
    case $option in
        --start)
            exec systemctl --user start quickshell-daemon.service
            ;;
        --restart)
            exec systemctl --user restart quickshell-daemon.service
            ;;
        *)
            fail_usage
            ;;
    esac
}

# The overview is a resident process of its own (GPU rendering, see
# overview.qml)
run_overview() {
    local qml=$dir/overview.qml
    case $option in
        --start) ;;
        --restart)
            stop_instance "$qml"
            ;;
        "")
            exec hyprctl dispatch 'hl.dsp.event("quickshell-overview")' >/dev/null
            ;;
        *)
            fail_usage
            ;;
    esac
    exec qs -p "$qml" -n -d >/dev/null 2>&1
}

case $menu in
    daemon)
        run_daemon
        ;;
    overview)
        run_overview
        ;;
    launcher | clipboard | notifications)
        exec "$dir/ipc.sh" "$menu" toggle
        ;;
esac

if [[ ! -f $dir/$menu.qml ]]; then
    echo "no such menu: $menu" >&2
    exit 1
fi
exec "$dir/ipc.sh" menus toggle "$menu"
