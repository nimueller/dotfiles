#!/usr/bin/env bash
# Runs as root before the system goes to sleep (fuse-before-sleep.service,
# from system/setup.sh): cuts off FUSE mounts that no longer answer.
# The network goes down before the processes are frozen. A process that then
# still waits for a network drive (gvfs, sshfs) can't be frozen: the suspend
# gives up after 20 s, during which nothing reacts, and the computer stays
# awake. Mounts without a waiting request are left alone.
set -u

connections=/sys/fs/fuse/connections
settle_seconds=0.5
patience_seconds=2

waiting_requests() {
    local count=0
    read -r count 2>/dev/null <"$connections/$1/waiting"
    echo "${count:-0}"
}

stuck_connections() {
    local connection
    for connection in "$connections"/*/; do
        connection=$(basename "$connection")
        if [[ -e "$connections/$connection/abort" ]] && (($(waiting_requests "$connection") > 0)); then
            echo "$connection"
        fi
    done
}

# The mount point of a connection, whose number is the minor device number
mount_point() {
    awk -v device="0:$1" '$3 == device { print $5; exit }' /proc/self/mountinfo
}

# gvfs starts its FUSE part only together with the daemon
restart_gvfs() {
    local user
    user=$(stat --format %U "$(dirname "$1")") || return
    umount --lazy "$1" 2>/dev/null
    systemctl --user --machine="$user@" --no-block restart gvfs-daemon.service
}

# Terminals redraw their prompt when the screen changes, so requests can
# still start now
sleep "$settle_seconds"
mapfile -t suspects < <(stuck_connections)
if ((${#suspects[@]} == 0)); then
    exit 0
fi

sleep "$patience_seconds"
for connection in "${suspects[@]}"; do
    if (($(waiting_requests "$connection") == 0)); then
        continue
    fi
    mount=$(mount_point "$connection")
    echo "No answer from ${mount:-connection $connection}, cutting it off"
    echo 1 >"$connections/$connection/abort"
    if [[ "$mount" == */gvfs ]]; then
        restart_gvfs "$mount"
    fi
done
