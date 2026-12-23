#!/bin/sh

PATH="${AT_ASST_ROUTE_PATH:-/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin}"
LOG_FILE="${AT_ASST_DHCP_SOURCE_LOG:-/var/log/ATAsst/dhcp-source-route.log}"

log_message() {
    mkdir -p "$(dirname "$LOG_FILE")" 2>/dev/null || true
    printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" >> "$LOG_FILE" 2>/dev/null || true
}

get_dynamic_cidr() {
    ip -4 -o addr show dev "$1" scope global 2>/dev/null | awk '
        $3 == "inet" && / dynamic / { print $4; exit }
    '
}

get_default_route() {
    route_info=$(ip -4 route show default dev "$1" proto dhcp 2>/dev/null | head -n 1)
    if [ -z "$route_info" ]; then
        route_info=$(ip -4 route show default dev "$1" 2>/dev/null | head -n 1)
    fi
    printf '%s\n' "$route_info"
}

fix_interface_source() {
    iface="$1"
    dhcp_cidr=$(get_dynamic_cidr "$iface")
    if [ -z "$dhcp_cidr" ]; then
        return 2
    fi

    route_info=$(get_default_route "$iface")
    if [ -z "$route_info" ]; then
        log_message "$iface 有 DHCP 地址但未找到默认路由"
        return 1
    fi

    dhcp_ip="${dhcp_cidr%/*}"
    current_src=$(printf '%s\n' "$route_info" | awk '
        { for (i = 1; i <= NF; i++) if ($i == "src") { print $(i + 1); exit } }
    ')
    if [ "$current_src" = "$dhcp_ip" ]; then
        return 0
    fi

    gateway=$(printf '%s\n' "$route_info" | awk '
        { for (i = 1; i <= NF; i++) if ($i == "via") { print $(i + 1); exit } }
    ')
    metric=$(printf '%s\n' "$route_info" | awk '
        { for (i = 1; i <= NF; i++) if ($i == "metric") { print $(i + 1); exit } }
    ')
    if [ -z "$gateway" ]; then
        log_message "$iface 的默认路由缺少网关"
        return 1
    fi

    set -- ip -4 route replace default via "$gateway" dev "$iface" proto dhcp
    if [ -n "$metric" ]; then
        set -- "$@" metric "$metric"
    fi
    set -- "$@" src "$dhcp_ip"
    if ! "$@"; then
        log_message "$iface 设置 DHCP 默认源地址失败: $dhcp_ip"
        return 1
    fi
    log_message "$iface 默认路由源地址已设置为 DHCP 地址 $dhcp_ip"
}

if [ "${1:-}" = "--all" ]; then
    status=0
    for iface in $(ip -o link show up 2>/dev/null | awk -F': ' '{ print $2 }' | cut -d'@' -f1); do
        fix_interface_source "$iface"
        rc=$?
        if [ "$rc" -eq 1 ]; then
            status=1
        fi
    done
    exit "$status"
fi

if [ -z "${1:-}" ]; then
    exit 1
fi
fix_interface_source "$1"
rc=$?
exit "$rc"
