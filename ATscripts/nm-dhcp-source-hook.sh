#!/bin/sh

PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
MARKER_FILE="${AT_ASST_NM_RETAINED_UUID_FILE:-/etc/mihomo/nm-dhcp-retained.uuid}"
ROUTE_HELPER="${AT_ASST_DHCP_ROUTE_HELPER:-/etc/mihomo/scripts/dhcp-source-route.sh}"

[ -n "${DEVICE_IFACE:-}" ] || exit 0
[ -n "${CONNECTION_UUID:-}" ] || exit 0
[ -r "$MARKER_FILE" ] || exit 0
[ "$(cat "$MARKER_FILE" 2>/dev/null)" = "$CONNECTION_UUID" ] || exit 0

case "${2:-}" in
    up|dhcp4-change|reapply) ;;
    *) exit 0 ;;
esac

if [ -f "$ROUTE_HELPER" ]; then
    exec /bin/sh "$ROUTE_HELPER" "$DEVICE_IFACE"
fi
exit 1
