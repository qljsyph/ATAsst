#!/bin/sh

PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
ROUTE_HELPER="${AT_ASST_DHCP_ROUTE_HELPER:-/etc/mihomo/scripts/dhcp-source-route.sh}"

if [ -n "${1:-}" ] && [ -f "$ROUTE_HELPER" ]; then
    exec /bin/sh "$ROUTE_HELPER" "$1"
fi
exit 1
