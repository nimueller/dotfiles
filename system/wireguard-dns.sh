#!/usr/bin/env bash
# NetworkManager dispatcher script (/etc/NetworkManager/dispatcher.d, from
# system/setup.sh): while a WireGuard tunnel carries all traffic, its DNS
# servers answer every name, not only its search domains.
#
# A WireGuard connection whose allowed IPs include 0.0.0.0/0 gets its default
# route in a routing table of its own. systemd-resolved still only sends it
# the names of its search domains (e.g. the router's local domain) and asks
# the local network's DNS for everything else: the names of the network at
# the other end don't resolve, and the local network sees every lookup.
# The routing domain "~." and a negative DNS priority make the tunnel's DNS
# the only one while it's up. Set once on the connection itself, so a
# connection imported again gets it at its next start.
#
# That makes a tunnel that starts before the network a dead end: at boot it
# comes up before the Wi-Fi, can't resolve its endpoint's host name, and
# afterwards every lookup, including the endpoint's, goes into the tunnel
# that has nowhere to send it. So when another connection comes up and such
# a tunnel's DNS server doesn't answer, the tunnel is started again, now
# with a network to resolve its endpoint on. It is taken down first: starting
# it again while it's up may keep its DNS in place, and the endpoint's lookup
# would go into the dead tunnel once more. If it still doesn't answer, it is
# tried again a few times.
set -u

interface=$1
action=$2
uuid=${CONNECTION_UUID:-}
all_names="~."
dns_priority=-50
# Right after the network comes up, a working tunnel needs a few seconds for
# its new handshake: one answer to any of these pings is enough
ping_count=3
ping_timeout=2
# Seconds to wait for the restart
restart_timeout=20
restart_tries=3

# is_wireguard uuid
is_wireguard() {
    [ "$(nmcli -g connection.type connection show "$1")" = wireguard ]
}

# is_full_tunnel device: a default route through it, in whichever table
is_full_tunnel() {
    local routes
    routes=$(ip -4 route show table all default dev "$1")
    [ -n "$routes" ]
}

# has_all_names uuid; nmcli -g lists the search domains separated by commas
has_all_names() {
    local domains
    domains=$(nmcli -g ipv4.dns-search connection show "$1")
    [[ ",$domains," == *",$all_names,"* ]]
}

# answers_dns uuid device: its first IPv4 DNS server replies through it
answers_dns() {
    local servers server
    servers=$(nmcli -g ipv4.dns connection show "$1")
    server=${servers%%,*}
    if [ -z "$server" ]; then
        return 0
    fi
    ping -c "$ping_count" -W "$ping_timeout" -I "$2" "$server" >/dev/null 2>&1
}

# A WireGuard tunnel came up: let its DNS answer all names
handle_wireguard_up() {
    if ! is_full_tunnel "$interface" || has_all_names "$uuid"; then
        return 0
    fi
    nmcli connection modify "$uuid" \
        +ipv4.dns-search "$all_names" \
        ipv4.dns-priority "$dns_priority" \
        ipv6.dns-priority "$dns_priority" || return 1
    nmcli device reapply "$interface"
}

is_active() {
    nmcli -g UUID connection show --active | grep -qxF "$1"
}

# restart_tunnel uuid device: until its DNS server answers
restart_tunnel() {
    local try
    for ((try = 1; try <= restart_tries; try++)); do
        # Turned off in the meantime, e.g. by the user: leave it off
        if ! is_active "$1"; then
            return 0
        fi
        nmcli --wait "$restart_timeout" connection down "$1"
        # If it doesn't start, it stays off, and the network's own DNS answers
        nmcli --wait "$restart_timeout" connection up "$1" || return 1
        if answers_dns "$1" "$2"; then
            return 0
        fi
    done
    echo "$2 still doesn't answer after $restart_tries restarts" >&2
    return 1
}

# Another connection came up: start again the full tunnels that are stuck
restart_stuck_tunnels() {
    local active_uuid type device
    while IFS=: read -r active_uuid type device; do
        if [ "$type" != wireguard ] || [ -z "$device" ]; then
            continue
        fi
        if ! has_all_names "$active_uuid" || answers_dns "$active_uuid" "$device"; then
            continue
        fi
        restart_tunnel "$active_uuid" "$device"
    done < <(nmcli -g UUID,TYPE,DEVICE connection show --active)
}

# NetworkManager also reports the loopback interface, at boot before there is
# any network: restarting a tunnel then is in vain and delays the event of the
# Wi-Fi that follows
if [ "$action" != up ] || [ -z "$uuid" ] || [ "$interface" = lo ]; then
    exit 0
fi
if is_wireguard "$uuid"; then
    handle_wireguard_up
else
    restart_stuck_tunnels
fi
