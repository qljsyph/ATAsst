#!/bin/sh

PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
MARKER_FILE="${AT_ASST_NETPLAN_IFACE_FILE:-/etc/mihomo/netplan-dhcp-source.iface}"
ROUTE_HELPER="${AT_ASST_DHCP_ROUTE_HELPER:-/etc/mihomo/scripts/dhcp-source-route.sh}"

IFACE="${1:-}"
if [ -z "$IFACE" ] && [ -r "$MARKER_FILE" ]; then
    IFACE=$(cat "$MARKER_FILE" 2>/dev/null)
fi

if [ -n "$IFACE" ] && [ -f "$ROUTE_HELPER" ]; then
    exec /bin/sh "$ROUTE_HELPER" "$IFACE"
fi
exit 1
