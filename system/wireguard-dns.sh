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
set -u

interface=$1
action=$2
uuid=${CONNECTION_UUID:-}
all_names="~."
dns_priority=-50

is_wireguard() {
    [ "$(nmcli -g connection.type connection show "$uuid")" = wireguard ]
}

# A full tunnel: a default route through it, in whichever table
is_full_tunnel() {
    local routes
    routes=$(ip -4 route show table all default dev "$interface")
    [ -n "$routes" ]
}

# nmcli -g lists the search domains separated by commas
has_all_names() {
    local domains
    domains=$(nmcli -g ipv4.dns-search connection show "$uuid")
    [[ ",$domains," == *",$all_names,"* ]]
}

if [ "$action" != up ] || [ -z "$uuid" ]; then
    exit 0
fi
if ! is_wireguard || ! is_full_tunnel || has_all_names; then
    exit 0
fi
nmcli connection modify "$uuid" \
    +ipv4.dns-search "$all_names" \
    ipv4.dns-priority "$dns_priority" \
    ipv6.dns-priority "$dns_priority" || exit 1
nmcli device reapply "$interface"
