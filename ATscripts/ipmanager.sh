#!/bin/bash
# =========================================
# 网络配置管理
# =========================================
# v1.13.11
# 颜色变量
GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m'

clear
# ==============================
# 日志文件初始化与 log 函数
# ==============================
LOG_DIR="/var/log/ATAsst"
LOG_FILE="$LOG_DIR/ipmanager.log"
sudo mkdir -p "$LOG_DIR"
sudo touch "$LOG_FILE"
sudo chown root:root "$LOG_FILE"
sudo chmod 644 "$LOG_FILE"

# 定义 log 函数
log() {
    local msg="$*"
    echo "$(date '+%F %T') [cWxqc3lwaA==] $msg" | sudo tee -a "$LOG_FILE" > /dev/null
}

log_separator() {
    echo "========================================================" | sudo tee -a "$LOG_FILE" > /dev/null
    echo "$(date '+%F %T') --- 新的操作开始 ---" | sudo tee -a "$LOG_FILE" > /dev/null
    echo "========================================================" | sudo tee -a "$LOG_FILE" > /dev/null
}

# ==============================
# 日志轮换
# ==============================
if ! command -v logrotate >/dev/null 2>&1; then
    echo "⚠️ logrotate 未安装，正在安装..."
    sudo apt update
    sudo apt install -y logrotate
fi

LOGROTATE_CONF="/etc/logrotate.d/ipmanager"
sudo tee "$LOGROTATE_CONF" > /dev/null <<EOL
$LOG_FILE {
    daily
    rotate 7
    missingok
    notifempty
    create 644 root root
}
EOL

log "logrotate 配置完成，文件: $LOGROTATE_CONF"

log_separator
log "网络管理器启动"

# 全局 run_and_log 函数
run_and_log() {
    local cmd="$*"
    log "CMD: $cmd"
    if output=$(eval "$cmd" 2>&1); then
        if [ -n "$output" ]; then
            log "OK: $output"
        else
            log "OK"
        fi
        return 0
    else
        log "ERROR: $output"
        return 1
    fi
}

# 通用菜单循环函数
menu_loop() {
    local mode="$1"
    local fn_static="$2"
    local fn_dhcp="$3"
    local fn_show="$4"
    shift 4
    local extra_opts=("$@")

    while true; do
        echo "=============================="
        echo "         网络配置工具"
        echo "=============================="
        echo "1）设置静态 IP"
        echo "2）切换为 DHCP 模式"
        echo "3）查看当前网络配置"
        local opt_idx=4
        local opt_map=()
        for extra in "${extra_opts[@]}"; do
            local opt_label="${extra%%:*}"
            local opt_fn="${extra#*:}"
            echo "${opt_idx}）${opt_label}"
            opt_map[opt_idx]="$opt_fn"
            ((opt_idx++))
        done
        echo "${opt_idx}）退出"
        if ! read -rp "请输入选项 [1-${opt_idx}]: " MENU_OPTION; then
            echo
            echo "输入结束，退出网络配置工具。"
            log "输入结束，退出网络配置工具"
            exit 0
        fi
        case "$MENU_OPTION" in
            1)
                $fn_static
                ;;
            2)
                $fn_dhcp
                ;;
            3)
                $fn_show
                ;;
            *)  
                if [[ $MENU_OPTION -ge 4 && $MENU_OPTION -lt $opt_idx ]]; then
                    fn="${opt_map[$MENU_OPTION]}"
                    if [ -n "$fn" ]; then
                        $fn
                    else
                        echo "未知选项"
                    fi
                elif [[ $MENU_OPTION -eq $opt_idx ]]; then
                    echo "已退出。"
                    log "用户退出网络配置工具"
                    exit 0
                else
                    echo -e "${RED}无效选项，请输入 1~${opt_idx}。${NC}"
                fi
                ;;
        esac
    done
}
#查看配置函数
show_network_config() {
    local mode="$1"       # "netplan" 或 "nmcli"
    local iface="$2"
    local con_name="$3"   # NMCLI模式传递连接名，否则可空

    echo -e "${YELLOW}当前网络配置:${NC}"

    if [ "$mode" = "netplan" ]; then
        ip addr show "$iface" | grep "inet "
        echo
        echo -e "${YELLOW}默认网关:${NC}"
        ip route show default
        echo
        echo -e "${YELLOW}DNS 服务器:${NC}"
        grep 'nameserver' /etc/resolv.conf || echo "无 DNS 服务器配置"

    elif [ "$mode" = "nmcli" ]; then
        echo "连接名称：$con_name"
        echo "网卡名称：$iface"
        IPV4_METHOD=$(nmcli -g ipv4.method con show "$con_name" 2>/dev/null)
        case "$IPV4_METHOD" in
            manual) MODE_DESC="静态 IP";;
            auto)   MODE_DESC="DHCP（自动）";;
            disabled) MODE_DESC="IPv4 已禁用";;
            *)      MODE_DESC="$IPV4_METHOD";;
        esac
        echo "IP 模式：$MODE_DESC"
        nmcli dev show "$iface" | grep -E "IP4\.ADDRESS|IP4\.GATEWAY|IP4\.DNS" || true
    fi

    log "显示网络配置: $iface ($mode)"
}

cleanup() {
    echo -e "\n${YELLOW}已中断，退出程序。${NC}"
    log "用户中断脚本"
    exit 130
}
trap cleanup INT TERM

mapfile -t RAW_IFACES < <(ip -br link show | awk '{print $1}' | grep -v "^lo")

declare -A DEV_PATHS
declare -A MACS
ALL_IFACES=()

for IF in "${RAW_IFACES[@]}"; do
    MAC=$(cat "/sys/class/net/$IF/address" 2>/dev/null | tr '[:upper:]' '[:lower:]')
    DEV_PATH=$(readlink -f "/sys/class/net/$IF/device" 2>/dev/null)

    if [[ -n "$MAC" && -n "${MACS[$MAC]}" ]]; then
        continue
    fi

    if [[ -n "$DEV_PATH" && -n "${DEV_PATHS[$DEV_PATH]}" ]]; then
        continue
    fi

    [[ -n "$MAC" ]] && MACS["$MAC"]=1
    [[ -n "$DEV_PATH" ]] && DEV_PATHS["$DEV_PATH"]=1
    ALL_IFACES+=("$IF")
done

#分类函数
get_iface_type() {
    local IF="$1"
    local TYPE_FILE="/sys/class/net/$IF/type"

    if [[ -d "/sys/class/net/$IF/wireless" ]]; then
        echo "Wi-Fi"
        return
    fi

    if [[ -f "$TYPE_FILE" ]]; then
        case "$(cat "$TYPE_FILE")" in
            1) echo "Ethernet" ;;
            772) echo "Virtual" ;;
            *) 
                if [[ "$IF" == *"tun"* || "$IF" == *"tap"* || "$IF" == *"docker"* ]]; then
                    echo "Virtual"
                else
                    echo "Unknown"
                fi
                ;;
        esac
    else
        echo "Unknown"
    fi
}

# 接口角色判断函数
get_iface_role() {
    local iface="$1"

    if [[ "$iface" == br* || "$iface" == docker* || "$iface" == tun* || "$iface" == tap* || "$iface" == Meta* ]]; then
        echo "Virtual"
        return
    fi

    if ip route show default 2>/dev/null | awk '{for (i=1; i<=NF; i++) if ($i == "dev") print $(i+1)}' | grep -Fxq "$iface"; then
        echo "WAN"
        return
    fi

    if ip -4 addr show "$iface" 2>/dev/null | grep -qE 'inet (192\.168\.|10\.|172\.(1[6-9]|2[0-9]|3[01]))'; then
        echo "LAN"
        return
    fi
    # 未获取IP但属于物理以太网接口时，默认视为LAN管理口
    if [[ "$(get_iface_type "$iface")" == "Ethernet" ]]; then
        echo "LAN"
        return
    fi

    echo "Other"
}

AUTO_SELECTED=false
IFACE=""
ROLE=""

if [ ${#ALL_IFACES[@]} -eq 0 ]; then
    echo -e "${RED}未找到任何网络接口，程序退出${NC}"
    log "未找到任何网络接口，退出脚本"
    exit 1
elif [ ${#ALL_IFACES[@]} -eq 1 ]; then
    IFACE="${ALL_IFACES[0]}"
    TYPE=$(get_iface_type "$IFACE")
    echo -e "${YELLOW}检测到单一网络接口：$IFACE [$TYPE]${NC}"
    log "检测到单一网络接口: $IFACE [$TYPE]"
    AUTO_SELECTED=true

else
    echo "检测到多个网络接口（物理去重 + 保留虚拟接口）："

    # 循环显示接口和角色
    i=1
    for iface in "${ALL_IFACES[@]}"; do
        type=$(get_iface_type "$iface")
        role=$(get_iface_role "$iface")
        if [[ "$role" == "Virtual" ]]; then
            printf "%d）%-12s [%s / %s / 不建议修改]\n" "$i" "$iface" "$type" "$role"
        else
            printf "%d）%-12s [%s / %s]\n" "$i" "$iface" "$type" "$role"
        fi
        ((i++))
    done

    AUTO_IFACE=""
    for iface in "${ALL_IFACES[@]}"; do
        role=$(get_iface_role "$iface")
        if [[ "$role" == "WAN" ]]; then
            AUTO_IFACE="$iface"
            break
        fi
    done

    if [[ -z "$AUTO_IFACE" ]]; then
        for iface in "${ALL_IFACES[@]}"; do
            [[ "$(get_iface_type "$iface")" == "Ethernet" ]] && AUTO_IFACE="$iface" && break
        done
    fi

    if [[ -n "$AUTO_IFACE" ]]; then
        AUTO_TYPE=$(get_iface_type "$AUTO_IFACE")
        AUTO_ROLE=$(get_iface_role "$AUTO_IFACE")
        echo
        read -rp "检测到 ${AUTO_ROLE} 接口 ${AUTO_IFACE} [${AUTO_TYPE}]，是否自动选择？(Y/n): " yn
        case $yn in
            [Nn]*) ;;  # 用户拒绝，则继续手动选择
            *) 
                IFACE="$AUTO_IFACE"
                TYPE=$(get_iface_type "$IFACE")
                ROLE=$(get_iface_role "$IFACE")
                echo -e "${YELLOW}已自动选择网卡：$IFACE [$TYPE / $ROLE]${NC}"
                log "自动选择网卡: $IFACE [$TYPE / $ROLE]"
                AUTO_SELECTED=true
                ;;
        esac
    fi

    # 手动选择
    if ! $AUTO_SELECTED; then
        echo
        read -rp "请选择要配置的网卡编号 [1-${#ALL_IFACES[@]}]: " SELECTED
        IFACE="${ALL_IFACES[((SELECTED-1))]}"
        TYPE=$(get_iface_type "$IFACE")
        ROLE=$(get_iface_role "$IFACE")

        if [[ "$ROLE" == "Virtual" ]]; then
            echo -e "${RED}⚠️ 检测到虚拟接口（如 Docker/VPN/TUN），不建议修改。${NC}"
            read -rp "仍然继续？[y/N]: " CONTINUE_VIRTUAL

            if [[ ! "$CONTINUE_VIRTUAL" =~ ^[Yy]$ ]]; then
                echo "已取消选择，重新启动检测。"
                log "用户取消选择虚拟接口: $IFACE"
                exec "$0"
            fi
        fi

        echo -e "${YELLOW}已选择网卡：$IFACE [$TYPE]${NC}"
        log "用户选择网卡: $IFACE [$TYPE]"
    fi
fi

TYPE=$(get_iface_type "$IFACE")
ROLE=$(get_iface_role "$IFACE")
echo -e "${YELLOW}接口角色：$ROLE${NC}"
log "最终选择网卡: $IFACE [$TYPE / $ROLE]"

is_ipv4_address() {
    local ip="$1"
    local octet
    local -a octets=()

    [[ "$ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
    local IFS='.'
    read -r -a octets <<< "$ip"
    for octet in "${octets[@]}"; do
        ((10#$octet <= 255)) || return 1
    done
    return 0
}

is_ipv4_cidr() {
    local cidr="$1"
    local address prefix

    [[ "$cidr" == */* ]] || return 1
    address="${cidr%/*}"
    prefix="${cidr#*/}"
    [[ "$prefix" =~ ^[0-9]{1,2}$ ]] || return 1
    ((10#$prefix <= 32)) || return 1
    is_ipv4_address "$address"
}

wait_for_ipv4_address() {
    local iface="$1"
    local expected_address="$2"
    local max_attempts="${3:-10}"
    local attempt

    for ((attempt = 1; attempt <= max_attempts; attempt++)); do
        if ip -4 -o addr show dev "$iface" 2>/dev/null | awk -v expected="$expected_address" '
            {
                split($4, address, "/")
                if (address[1] == expected) found = 1
            }
            END { exit !found }
        '; then
            return 0
        fi
        sleep 1
    done
    return 1
}

wait_for_any_ipv4() {
    local iface="$1"
    local max_attempts="${2:-15}"
    local attempt

    for ((attempt = 1; attempt <= max_attempts; attempt++)); do
        if ip -4 -o addr show dev "$iface" scope global 2>/dev/null | awk '
            $3 == "inet" { found = 1 }
            END { exit !found }
        '; then
            return 0
        fi
        sleep 1
    done
    return 1
}

get_current_ipv4_cidrs() {
    local iface="$1"
    ip -4 -o addr show dev "$iface" scope global 2>/dev/null | awk '
        $3 == "inet" { print $4 }
    '
}

get_dynamic_ipv4_cidr() {
    local iface="$1"
    ip -4 -o addr show dev "$iface" scope global 2>/dev/null | awk '
        $3 == "inet" && / dynamic / { print $4; exit }
    '
}

set_default_route_source_from_dhcp() {
    local iface="$1"
    local helper_file="/etc/mihomo/scripts/dhcp-source-route.sh"

    if [ ! -f "$helper_file" ]; then
        log "缺少 DHCP 源地址辅助脚本: $helper_file"
        return 1
    fi
    run_and_log "sudo /bin/sh \"$helper_file\" \"$iface\""
}

show_current_ipv4_addresses() {
    local iface="$1"
    local cidr
    local found=false

    echo "当前 IPv4 地址："
    while IFS= read -r cidr; do
        [ -n "$cidr" ] || continue
        echo "  - $cidr"
        found=true
    done < <(get_current_ipv4_cidrs "$iface")
    if [ "$found" != "true" ]; then
        echo "  - 暂无"
    fi
}

wait_for_new_ipv4() {
    local iface="$1"
    local previous_addresses="$2"
    local max_attempts="${3:-15}"
    local attempt
    local cidr

    for ((attempt = 1; attempt <= max_attempts; attempt++)); do
        while IFS= read -r cidr; do
            [ -n "$cidr" ] || continue
            if ! printf '%s\n' "$previous_addresses" | grep -Fxq -- "$cidr"; then
                return 0
            fi
        done < <(get_current_ipv4_cidrs "$iface")
        sleep 1
    done
    return 1
}

interface_has_default_gateway() {
    local iface="$1"
    local gateway="$2"

    ip -4 route show table all 2>/dev/null | awk -v target_iface="$iface" -v target_gateway="$gateway" '
        {
            has_destination = 0
            has_iface = 0
            has_gateway = 0
            for (i = 1; i <= NF; i++) {
                if ($i == "default" || $i == "0.0.0.0/0") has_destination = 1
                if ($i == "dev" && $(i + 1) == target_iface) has_iface = 1
                if ($i == "via" && $(i + 1) == target_gateway) has_gateway = 1
            }
            if (has_destination && has_iface && has_gateway) found = 1
        }
        END { exit !found }
    '
}

verify_static_interface() {
    local iface="$1"
    local expected_address="$2"
    local gateway="$3"
    local dns_servers="$4"
    local dns

    if ! wait_for_ipv4_address "$iface" "$expected_address"; then
        echo -e "${RED}未检测到目标 IPv4 地址：$expected_address${NC}"
        return 1
    fi
    if ! interface_has_default_gateway "$iface" "$gateway"; then
        echo -e "${RED}未检测到经 $iface 指向 $gateway 的默认路由。${NC}"
        return 1
    fi
    for dns in $dns_servers; do
        if [[ -L /etc/resolv.conf ]]; then
            if ! sudo resolvectl dns "$iface" 2>/dev/null | grep -Fqw -- "$dns"; then
                echo -e "${RED}未检测到 DNS：$dns${NC}"
                return 1
            fi
        elif ! awk '$1 == "nameserver" { print $2 }' /etc/resolv.conf | grep -Fxq -- "$dns"; then
            echo -e "${RED}未检测到 DNS：$dns${NC}"
            return 1
        fi
    done
    return 0
}

INTERFACES_VISITED_FILES=()

expand_interfaces_source_files() {
    local file="$1"
    local keyword value included basename seen

    [ -f "$file" ] || return 0
    for seen in "${INTERFACES_VISITED_FILES[@]}"; do
        if [ "$seen" = "$file" ]; then
            return 0
        fi
    done
    INTERFACES_VISITED_FILES+=("$file")
    printf '%s\n' "$file"

    while read -r keyword value _; do
        case "$keyword" in
            source)
                [ -n "$value" ] || continue
                value="${value#\"}"
                value="${value%\"}"
                case "$value" in
                    /*) ;;
                    *) value="/etc/network/$value" ;;
                esac
                for included in $value; do
                    if [ -f "$included" ]; then
                        expand_interfaces_source_files "$included"
                    fi
                done
                ;;
            source-directory)
                [ -n "$value" ] || continue
                value="${value#\"}"
                value="${value%\"}"
                case "$value" in
                    /*) ;;
                    *) value="/etc/network/$value" ;;
                esac
                for included in "$value"/*; do
                    [ -f "$included" ] || continue
                    basename="${included##*/}"
                    [[ "$basename" =~ ^[a-zA-Z0-9_-]+$ ]] || continue
                    expand_interfaces_source_files "$included"
                done
                ;;
        esac
    done < "$file"
}

find_interfaces_config_files() {
    local iface="$1"
    local file

    INTERFACES_VISITED_FILES=()
    while IFS= read -r file; do
        [ -n "$file" ] || continue
        if awk -v iface="$iface" '
            $1 == "iface" && $2 == iface && $3 == "inet" { found = 1 }
            END { exit !found }
        ' "$file"; then
            printf '%s\n' "$file"
        fi
    done < <(expand_interfaces_source_files "/etc/network/interfaces")
}

find_interfaces_stanza_definitions() {
    local iface="$1"
    local file

    while IFS= read -r file; do
        [ -n "$file" ] || continue
        awk -v iface="$iface" '
            !in_stanza && $1 == "iface" && $2 == iface && $3 == "inet" {
                occurrence++
                printf "%s\t%d\t%s\t%d\n", FILENAME, FNR, $4, occurrence
            }
        ' "$file"
    done < <(find_interfaces_config_files "$iface")
}

has_interfaces_stanza() {
    find_interfaces_config_files "$IFACE" | grep -q .
}

find_direct_netplan_files() {
    local file line key
    local iface="$1"

    for file in /etc/netplan/*.yaml; do
        [ -f "$file" ] || continue
        while IFS= read -r line; do
            [[ "$line" =~ ^[[:space:]]+ ]] || continue
            line="${line#"${line%%[![:space:]]*}"}"
            key="${line%%:*}"
            if [ "$key" = "$iface" ]; then
                printf '%s\n' "$file"
                break
            fi
        done < "$file"
    done
}

NETPLAN_PYTHON=""
NETPLAN_CONFIG_FILE=""
NETPLAN_DEFINITION_COUNT=0
NETPLAN_DEFINITIONS=()

detect_netplan_python() {
    local candidate
    local python_from_path=""

    python_from_path=$(command -v python3 2>/dev/null || true)
    for candidate in /usr/bin/python3 /usr/local/bin/python3 "$python_from_path"; do
        [ -n "$candidate" ] || continue
        [ -x "$candidate" ] || continue
        if sudo "$candidate" -c 'import yaml' >/dev/null 2>&1; then
            NETPLAN_PYTHON="$candidate"
            return 0
        fi
    done
    return 1
}

ensure_netplan_python() {
    if detect_netplan_python; then
        return 0
    fi

    echo "检测到缺少 python3-yaml，正在尝试安装..."
    log "缺少 python3-yaml，尝试通过系统包管理器安装"
    if command -v apt-get >/dev/null 2>&1; then
        if ! sudo apt-get update -qq; then
            log "apt-get update 失败，继续尝试使用现有软件源缓存"
        fi
        if ! sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y python3 python3-yaml; then
            log "apt-get 安装 python3-yaml 失败"
        fi
    elif command -v dnf >/dev/null 2>&1; then
        sudo dnf install -y python3-pyyaml || log "dnf 安装 python3-pyyaml 失败"
    elif command -v yum >/dev/null 2>&1; then
        sudo yum install -y python3-pyyaml || log "yum 安装 python3-pyyaml 失败"
    else
        echo "未找到 apt-get/dnf/yum，请手动安装 python3-yaml。"
        log "未找到可用的包管理器，无法安装 python3-yaml"
    fi

    if detect_netplan_python; then
        echo -e "${GREEN}python3-yaml 已安装并通过检测。${NC}"
        return 0
    fi
    echo -e "${RED}仍在当前 Python 环境中找不到 PyYAML，请安装 python3-yaml 后重试。${NC}"
    echo "Ubuntu/Debian 可执行：sudo apt-get update && sudo apt-get install -y python3-yaml"
    log "安装后仍未检测到可用的 PyYAML"
    return 1
}

discover_netplan_definitions() {
    local iface="$1"

    sudo "$NETPLAN_PYTHON" - "$iface" <<'PY'
import fnmatch
import glob
import sys

try:
    import yaml
except ImportError:
    sys.exit(2)

iface = sys.argv[1]

def matches_interface(key, config):
    if key == iface:
        return True
    match = config.get("match") if isinstance(config, dict) else None
    if not isinstance(match, dict):
        return False
    patterns = match.get("name")
    if isinstance(patterns, str):
        patterns = [patterns]
    if not isinstance(patterns, list):
        return False
    return any(isinstance(pattern, str) and fnmatch.fnmatchcase(iface, pattern) for pattern in patterns)

for path in sorted(glob.glob("/etc/netplan/*.yaml")):
    try:
        with open(path, "r", encoding="utf-8") as config_file:
            data = yaml.safe_load(config_file) or {}
    except (OSError, ValueError, yaml.YAMLError):
        continue
    network = data.get("network") if isinstance(data, dict) else None
    if not isinstance(network, dict):
        continue
    for section_name in ("ethernets", "wifis"):
        section = network.get(section_name)
        if not isinstance(section, dict):
            continue
        for key, config in section.items():
            if matches_interface(str(key), config):
                print(f"{path}\t{section_name}\t{key}")
PY
}

refresh_netplan_config_file() {
    local iface="$1"
    local definition last_definition path section key

    ensure_netplan_python || return 1
    NETPLAN_DEFINITIONS=()
    while IFS=$'\t' read -r path section key; do
        [ -n "$path" ] || continue
        NETPLAN_DEFINITIONS+=("$path|$section|$key")
    done < <(discover_netplan_definitions "$iface")

    NETPLAN_DEFINITION_COUNT=${#NETPLAN_DEFINITIONS[@]}
    if [ "$NETPLAN_DEFINITION_COUNT" -eq 0 ]; then
        NETPLAN_CONFIG_FILE=""
        return 1
    fi

    last_definition="${NETPLAN_DEFINITIONS[$((NETPLAN_DEFINITION_COUNT - 1))]}"
    NETPLAN_CONFIG_FILE="${last_definition%%|*}"
    if [ "$NETPLAN_DEFINITION_COUNT" -gt 1 ]; then
        echo -e "${YELLOW}检测到 $NETPLAN_DEFINITION_COUNT 个 Netplan 定义，将使用最后加载的一项：${NC}"
        for definition in "${NETPLAN_DEFINITIONS[@]}"; do
            path="${definition%%|*}"
            definition="${definition#*|}"
            section="${definition%%|*}"
            key="${definition#*|}"
            echo "  - $path [$section.$key]"
        done
        log "检测到多个 Netplan 定义: ${NETPLAN_DEFINITIONS[*]}"
    fi
    return 0
}

confirm_netplan_target() {
    local confirm
    if [ "$NETPLAN_DEFINITION_COUNT" -le 1 ]; then
        return 0
    fi
    echo "将只修改最后加载的配置：$NETPLAN_CONFIG_FILE"
    read -rp "确认继续？[y/N]: " confirm
    [[ "$confirm" =~ ^[Yy]$ ]]
}

NETPLAN_RENDERER=""
DIRECT_NETPLAN_FILES=()
while IFS= read -r file; do
    [ -n "$file" ] && DIRECT_NETPLAN_FILES+=("$file")
done < <(find_direct_netplan_files "$IFACE")

if detect_netplan_python; then
    refresh_netplan_config_file "$IFACE" || true
elif [ "${#DIRECT_NETPLAN_FILES[@]}" -gt 0 ]; then
    NETPLAN_CONFIG_FILE="${DIRECT_NETPLAN_FILES[$((${#DIRECT_NETPLAN_FILES[@]} - 1))]}"
else
    has_netplan_yaml=false
    for file in /etc/netplan/*.yaml; do
        if [ -f "$file" ]; then
            has_netplan_yaml=true
            break
        fi
    done
    if [ "$has_netplan_yaml" = "true" ] && command -v netplan >/dev/null 2>&1; then
        refresh_netplan_config_file "$IFACE" || true
    fi
fi

if [ -n "$NETPLAN_CONFIG_FILE" ] && grep -qE 'renderer:[[:space:]]*NetworkManager' "$NETPLAN_CONFIG_FILE" 2>/dev/null; then
    NETPLAN_RENDERER="NetworkManager"
fi

nm_manages_iface() {
    local iface="$1"
    local managed state

    command -v nmcli >/dev/null 2>&1 || return 1
    nmcli device show "$iface" >/dev/null 2>&1 || return 1

    managed=$(
        LC_ALL=C nmcli -g GENERAL.NM-MANAGED device show "$iface" 2>/dev/null |
            head -n1
    )
    case "$managed" in
        yes|true|1)
            return 0
            ;;
        no|false|0)
            return 1
            ;;
    esac

    state=$(
        LC_ALL=C nmcli -t -f DEVICE,STATE device status 2>/dev/null |
            awk -F: -v iface="$iface" '$1 == iface { print $2; exit }'
    )

    [ -n "$state" ] || return 1
    case "$state" in
        unmanaged|"connected (externally)"|"disconnected (externally)")
            return 1
            ;;
        *)
            return 0
            ;;
    esac
}

if command -v nmcli >/dev/null 2>&1 &&
    systemctl is-active --quiet NetworkManager &&
    nm_manages_iface "$IFACE"; then
    if [ "$NETPLAN_RENDERER" = "NetworkManager" ]; then
        NET_MODE="nmcli"
        log "Netplan+NetworkManager"
    else
        NET_MODE="nmcli"
        log "NetworkManager"
    fi
elif has_interfaces_stanza; then
    NET_MODE="interfaces"
    log "interfaces"
elif [ -n "$NETPLAN_CONFIG_FILE" ]; then
    NET_MODE="netplan"
    log "Netplan"
else
    NET_MODE="unknown"
    log "无法确定网络管理方式"
fi

echo -e "${YELLOW}检测到网络接口: $IFACE${NC}"
log "检测到网络接口: $IFACE, 网络管理方式: $NET_MODE"

echo "当前检测到的网卡：$IFACE"
log "检测到网卡: $IFACE"
echo

if [ "$NET_MODE" = "interfaces" ]; then
    log "检测到 interfaces 管理模式"

    INTERFACE="$IFACE"
    INTERFACES_FILE="/etc/network/interfaces"
    INTERFACES_BACKUP_FILE=""
    INTERFACES_TARGET_OCCURRENCE=1
    INTERFACES_TARGETS=()
    DNS_BACKUP_MODE=""
    DNS_BACKUP_FILE=""
    DNS_BACKUP_CONTENT=""

    log "检测到 Debian 系统，进入 Debian 网络管理逻辑"

    echo "=============================="
    echo "         网络配置工具"
    echo "=============================="
    echo -e "${YELLOW}检测到的网络接口是: $INTERFACE${NC}"

    get_interfaces_stanza_value() {
        local directive="$1"

        awk -v iface="$INTERFACE" -v target="$INTERFACES_TARGET_OCCURRENCE" -v directive="$directive" '
            BEGIN {
                occurrence = 0
                in_stanza = 0
            }
            !in_stanza && $1 == "iface" && $2 == iface && $3 == "inet" {
                occurrence++
                if (occurrence == target) in_stanza = 1
                next
            }
            in_stanza {
                if ($0 ~ /^[[:space:]]*$/ || $0 ~ /^[[:space:]]*#/) next
                if ($0 ~ /^[[:space:]]+/) {
                    if ($1 == directive) {
                        print $2
                        exit
                    }
                    next
                }
                exit
            }
        ' "$INTERFACES_FILE"
    }

    get_interfaces_retained_static_cidr() {
        awk -v iface="$INTERFACE" -v target="$INTERFACES_TARGET_OCCURRENCE" '
            BEGIN {
                occurrence = 0
                in_stanza = 0
            }
            $1 == "iface" && $2 == iface && $3 == "inet" {
                occurrence++
                if (occurrence == target) in_stanza = 1
                next
            }
            in_stanza {
                if ($0 ~ /AT_ASST_RETAINED_STATIC=/) {
                    value = $0
                    sub(/^.*AT_ASST_RETAINED_STATIC=/, "", value)
                    sub(/[[:space:]].*$/, "", value)
                    print value
                    exit
                }
                if ($0 ~ /^[[:space:]]*$/ || $0 ~ /^[[:space:]]*#/) next
                if ($0 ~ /^[[:space:]]+/) next
                exit
            }
        ' "$INTERFACES_FILE"
    }

    netmask_to_prefix() {
        local mask="$1"
        is_ipv4_address "$mask" || return 1
        awk -v mask="$mask" '
            BEGIN {
                split(mask, octets, ".")
                bits = 0
                zero_seen = 0
                for (i = 1; i <= 4; i++) {
                    value = octets[i] + 0
                    for (bit = 128; bit >= 1; bit /= 2) {
                        if (value >= bit) {
                            if (zero_seen) exit 1
                            bits++
                            value -= bit
                        } else {
                            zero_seen = 1
                        }
                    }
                }
                print bits
            }
        '
    }

    get_interfaces_dhcp_retained_cidr() {
        local retained address netmask prefix

        retained=$(get_interfaces_retained_static_cidr)
        if [ -n "$retained" ] && [[ "$retained" =~ ^([0-9]+\.){3}[0-9]+/[0-9]{1,2}$ ]]; then
            printf '%s\n' "$retained"
            return 0
        fi

        address=$(get_interfaces_stanza_value address)
        [ -n "$address" ] || return 1
        if [[ "$address" == */* ]]; then
            prefix="${address#*/}"
            address="${address%/*}"
        else
            netmask=$(get_interfaces_stanza_value netmask)
            if [ -n "$netmask" ]; then
                prefix=$(netmask_to_prefix "$netmask") || return 1
            else
                prefix=$(get_current_ipv4_cidrs "$INTERFACE" | awk -v expected="$address" '
                    {
                        split($0, parts, "/")
                        if (parts[1] == expected) {
                            print parts[2]
                            exit
                        }
                    }
                ')
            fi
        fi

        is_ipv4_address "$address" || return 1
        [[ "$prefix" =~ ^[0-9]{1,2}$ ]] || return 1
        ((10#$prefix <= 32)) || return 1
        printf '%s/%s\n' "$address" "$prefix"
    }

    prepare_interfaces_target() {
        local definition path line method occurrence selected_index=""
        local selected_label
        local -a labels=()

        INTERFACES_TARGETS=()
        while IFS=$'\t' read -r path line method occurrence; do
            [ -n "$path" ] || continue
            INTERFACES_TARGETS+=("$path"$'\t'"$line"$'\t'"$method"$'\t'"$occurrence")
            labels+=("$path 第${line}行 [method: $method]")
        done < <(find_interfaces_stanza_definitions "$INTERFACE")

        if [ "${#INTERFACES_TARGETS[@]}" -eq 0 ]; then
            echo -e "${RED}未找到 $INTERFACE 的 inet 配置段。${NC}"
            log "未找到 $INTERFACE 的 inet 配置段"
            return 1
        fi

        if [ "${#INTERFACES_TARGETS[@]}" -eq 1 ]; then
            selected_index=0
        else
            echo "检测到多个 $INTERFACE inet 配置段，请选择要修改的一项："
            select selected_label in "${labels[@]}"; do
                if [ -n "$selected_label" ] && [[ "$REPLY" =~ ^[0-9]+$ ]] && [ "$REPLY" -ge 1 ] && [ "$REPLY" -le "${#INTERFACES_TARGETS[@]}" ]; then
                    selected_index=$((REPLY - 1))
                    break
                fi
                echo "无效选择，请重新输入。"
            done
        fi

        if [ -z "$selected_index" ]; then
            return 1
        fi
        definition="${INTERFACES_TARGETS[$selected_index]}"
        IFS=$'\t' read -r path line method occurrence <<< "$definition"
        INTERFACES_FILE="$path"
        INTERFACES_TARGET_OCCURRENCE="$occurrence"
        echo -e "${YELLOW}将修改 $path 第 $line 行的 $INTERFACE inet 配置。${NC}"
        log "选择 interfaces 配置: file=$path line=$line method=$method occurrence=$occurrence"
        return 0
    }

    write_interfaces_stanza() {
        local mode="$1"
        local address="$2"
        local netmask="$3"
        local gateway="$4"
        local dns_servers="$5"
        local retained_cidr="$6"
        local backup_file temp_file

        backup_file="${INTERFACES_FILE}.bak-$(date +%Y%m%d-%H%M%S)-$$"
        if ! sudo cp -p "$INTERFACES_FILE" "$backup_file"; then
            echo -e "${RED}备份 $INTERFACES_FILE 失败，未修改配置。${NC}"
            log "备份 $INTERFACES_FILE 到 $backup_file 失败"
            return 1
        fi
        INTERFACES_BACKUP_FILE="$backup_file"
        log "interfaces 配置已备份到 $backup_file"

        temp_file=$(mktemp) || return 1

        if ! awk -v iface="$INTERFACE" -v mode="$mode" -v address="$address" \
            -v netmask="$netmask" -v gateway="$gateway" \
            -v dns_servers="$dns_servers" \
            -v retained_cidr="$retained_cidr" \
            -v target="$INTERFACES_TARGET_OCCURRENCE" '
            function trailing_comment(text, position) {
                position = index(text, "#")
                if (position > 0) return " " substr(text, position)
                return ""
            }
            function emit_static_missing() {
                if (mode != "static") return
                if (!address_seen) print "    address " address
                if (!netmask_seen) print "    netmask " netmask
                if (!gateway_seen) print "    gateway " gateway
            }
            function emit_retained_static() {
                if (mode != "dhcp" || retained_cidr == "") return
                print "    # AT_ASST_RETAINED_STATIC_BEGIN"
                print "    # AT_ASST_RETAINED_STATIC=" retained_cidr
                print "    up ip -4 addr replace " retained_cidr " dev " iface
                print "    up /bin/sh /etc/mihomo/scripts/interfaces-dhcp-source-hook.sh " iface
                print "    # AT_ASST_RETAINED_STATIC_END"
            }
            BEGIN {
                occurrence = 0
                in_stanza = 0
                skip_retained = 0
                address_seen = 0
                netmask_seen = 0
                gateway_seen = 0
                dns_seen = 0
            }
            {
                if (!in_stanza && $1 == "iface" && $2 == iface && $3 == "inet") {
                    occurrence++
                    if (occurrence == target) {
                        print "iface " iface " inet " mode trailing_comment($0)
                        in_stanza = 1
                        next
                    }
                }

                if (in_stanza) {
                    if ($0 ~ /AT_ASST_RETAINED_STATIC_BEGIN/) {
                        skip_retained = 1
                        next
                    }
                    if (skip_retained) {
                        if ($0 ~ /AT_ASST_RETAINED_STATIC_END/) skip_retained = 0
                        next
                    }
                    if ($0 ~ /^[[:space:]]*$/ || $0 ~ /^[[:space:]]*#/) {
                        print
                        next
                    }
                    if ($0 ~ /^[[:space:]]+/) {
                        directive = $1
                        comment = trailing_comment($0)
                        if (mode == "static") {
                            if (directive == "address") {
                                if (!address_seen) {
                                    print "    address " address comment
                                    address_seen = 1
                                } else {
                                    print
                                }
                                next
                            }
                            if (directive == "netmask") {
                                if (!netmask_seen) {
                                    print "    netmask " netmask comment
                                    netmask_seen = 1
                                } else {
                                    print
                                }
                                next
                            }
                            if (directive == "gateway") {
                                if (!gateway_seen) {
                                    print "    gateway " gateway comment
                                    gateway_seen = 1
                                } else if (comment != "") {
                                    print "    " substr(comment, 2)
                                }
                                next
                            }
                            if (directive == "broadcast" || directive == "network") {
                                if (comment != "") print "    " substr(comment, 2)
                                next
                            }
                            if (directive == "dns-nameservers") {
                                if (dns_servers != "") {
                                    if (!dns_seen) {
                                        print "    dns-nameservers " dns_servers comment
                                        dns_seen = 1
                                    } else if (comment != "") {
                                        print "    " substr(comment, 2)
                                    }
                                } else if (comment != "") {
                                    print "    " substr(comment, 2)
                                }
                                next
                            }
                            print
                            next
                        }

                        if (directive ~ /^(address|netmask|gateway|broadcast|network|pointopoint)$/) {
                            if (comment != "") print "    " substr(comment, 2)
                            next
                        }
                        print
                        next
                    }

                    emit_static_missing()
                    in_stanza = 0
                    emit_retained_static()
                }
                print
            }
            END {
                if (in_stanza) {
                    emit_static_missing()
                    emit_retained_static()
                }
                if (occurrence < target) exit 3
            }
        ' "$INTERFACES_FILE" > "$temp_file"; then
            rm -f "$temp_file"
            echo -e "${RED}生成新的 interfaces 配置失败，未修改原配置。${NC}"
            log "生成新的 $INTERFACES_FILE 失败"
            return 1
        fi

        if ! sudo sh -c 'cat "$1" > "$2"' sh "$temp_file" "$INTERFACES_FILE"; then
            sudo cp -p "$backup_file" "$INTERFACES_FILE" 2>/dev/null || true
            rm -f "$temp_file"
            echo -e "${RED}写入 interfaces 配置失败，已尝试恢复原配置。${NC}"
            log "写入 $INTERFACES_FILE 失败"
            return 1
        fi
        rm -f "$temp_file"
        log "已字段级更新 $INTERFACES_FILE 中第 $INTERFACES_TARGET_OCCURRENCE 个 $INTERFACE inet 配置段"
    }

    backup_interface_dns() {
        DNS_BACKUP_MODE=""
        DNS_BACKUP_FILE=""
        DNS_BACKUP_CONTENT=""

        if [[ -L /etc/resolv.conf ]]; then
            DNS_BACKUP_MODE="resolved"
            DNS_BACKUP_CONTENT=$(sudo resolvectl dns "$INTERFACE" 2>/dev/null | sed -n 's/^[^:]*:[[:space:]]*//p' | head -n1)
            log "已记录 $INTERFACE 当前 systemd-resolved DNS: ${DNS_BACKUP_CONTENT:-无}"
            return 0
        fi

        DNS_BACKUP_MODE="file"
        DNS_BACKUP_FILE=$(mktemp) || return 1
        if ! sudo cp -p /etc/resolv.conf "$DNS_BACKUP_FILE"; then
            rm -f "$DNS_BACKUP_FILE"
            DNS_BACKUP_FILE=""
            return 1
        fi
        log "已备份 /etc/resolv.conf 到 $DNS_BACKUP_FILE"
    }

    restore_interface_dns() {
        if [ "$DNS_BACKUP_MODE" = "resolved" ]; then
            if [ -n "$DNS_BACKUP_CONTENT" ]; then
                local -a old_dns=()
                read -r -a old_dns <<< "$DNS_BACKUP_CONTENT"
                sudo resolvectl dns "$INTERFACE" "${old_dns[@]}" >/dev/null 2>&1 || true
            else
                sudo resolvectl revert "$INTERFACE" >/dev/null 2>&1 || true
            fi
            sudo resolvectl reconfigure >/dev/null 2>&1 || true
        elif [ "$DNS_BACKUP_MODE" = "file" ] && [ -n "$DNS_BACKUP_FILE" ] && [ -f "$DNS_BACKUP_FILE" ]; then
            sudo cp -p "$DNS_BACKUP_FILE" /etc/resolv.conf 2>/dev/null || true
        fi
    }

    cleanup_interface_dns_backup() {
        if [ -n "$DNS_BACKUP_FILE" ] && [ -f "$DNS_BACKUP_FILE" ]; then
            rm -f "$DNS_BACKUP_FILE"
        fi
    }

    rollback_interfaces_network() {
        if [ -n "$INTERFACES_BACKUP_FILE" ] && [ -f "$INTERFACES_BACKUP_FILE" ]; then
            sudo cp -p "$INTERFACES_BACKUP_FILE" "$INTERFACES_FILE" 2>/dev/null || true
        fi
        restore_interface_dns
        if ! run_and_log "sudo systemctl restart networking"; then
            echo -e "${YELLOW}回滚后网络服务未能正常重启，请检查 $INTERFACES_FILE。${NC}"
        fi
    }

    set_if_static() {
        if ! prepare_interfaces_target; then
            return
        fi
        read -rp "请输入静态 IP 地址: " IP_ADDRESS
        if ! is_ipv4_address "$IP_ADDRESS"; then
            echo -e "${RED}IPv4 地址格式不正确。${NC}"
            return
        fi
        read -rp "请输入子网掩码（例如 255.255.255.0）: " NETMASK
        if ! [[ "$NETMASK" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
            echo "❌ 子网掩码格式不正确，使用默认 255.255.255.0"
            NETMASK="255.255.255.0"
        fi
        read -rp "请输入网关地址: " GATEWAY
        if ! is_ipv4_address "$GATEWAY"; then
            echo -e "${RED}网关地址格式不正确。${NC}"
            return
        fi
        read -rp "请输入 DNS 服务器地址 (多个地址用空格分隔): " DNS_SERVERS
        log "用户选择设置静态 IP: IP=$IP_ADDRESS NETMASK=$NETMASK GATEWAY=$GATEWAY DNS=$DNS_SERVERS"

        RESOLV_CONF_FILE="/etc/resolv.conf"

        if ! backup_interface_dns; then
            echo -e "${RED}备份当前 DNS 配置失败，未修改网络配置。${NC}"
            return
        fi
        if ! write_interfaces_stanza static "$IP_ADDRESS" "$NETMASK" "$GATEWAY" "$DNS_SERVERS"; then
            cleanup_interface_dns_backup
            return
        fi

        local -a dns_list=()
        read -r -a dns_list <<< "$DNS_SERVERS"
        if [[ -L /etc/resolv.conf ]]; then
            echo "⚠️ 检测到 systemd-resolved 管理 DNS，使用 resolvectl 设置"
            log "systemd-resolved 管理 DNS，使用 resolvectl 设置: ${dns_list[*]}"
            if [ "${#dns_list[@]}" -gt 0 ]; then
                run_and_log "sudo resolvectl dns $INTERFACE ${dns_list[*]}" || true
            fi
            run_and_log "sudo resolvectl reconfigure"
        else
            if ! {
                for dns in "${dns_list[@]}"; do
                    printf 'nameserver %s\n' "$dns"
                    log "写入 DNS: $dns 到 $RESOLV_CONF_FILE"
                done
            } | sudo tee "$RESOLV_CONF_FILE" > /dev/null; then
                echo -e "${RED}写入 DNS 配置失败，正在恢复原配置...${NC}"
                rollback_interfaces_network
                cleanup_interface_dns_backup
                return
            fi
        fi

        if ! run_and_log "sudo systemctl restart networking"; then
            echo -e "${RED}网络服务重启失败，正在恢复原配置...${NC}"
            rollback_interfaces_network
            cleanup_interface_dns_backup
            return
        fi
        if ! verify_static_interface "$INTERFACE" "$IP_ADDRESS" "$GATEWAY" "$DNS_SERVERS"; then
            echo -e "${RED}应用结果与输入不一致，正在恢复原配置...${NC}"
            log "静态配置应用后核验失败: IP=$IP_ADDRESS GATEWAY=$GATEWAY DNS=$DNS_SERVERS"
            rollback_interfaces_network
            cleanup_interface_dns_backup
            return
        fi
        cleanup_interface_dns_backup
        echo -e "${GREEN}静态 IP 地址和 DNS 配置完成并已核验！${NC}"
    }

    set_if_dhcp() {
        local retained_cidr

        log "用户选择切换为 DHCP 模式"
        if ! prepare_interfaces_target; then
            return
        fi
        retained_cidr=$(get_interfaces_dhcp_retained_cidr || true)
        if [ -n "$retained_cidr" ]; then
            echo -e "${YELLOW}将保留旧静态 IPv4：$retained_cidr（不保留旧默认网关）${NC}"
            log "切换 DHCP 后保留旧静态 IPv4: $retained_cidr"
        fi
        if ! backup_interface_dns; then
            echo -e "${RED}备份当前 DNS 配置失败，未修改网络配置。${NC}"
            return
        fi
        if ! write_interfaces_stanza dhcp "" "" "" "" "$retained_cidr"; then
            cleanup_interface_dns_backup
            return
        fi
        if ! run_and_log "sudo systemctl restart networking"; then
            echo -e "${RED}网络服务重启失败，正在恢复原配置...${NC}"
            rollback_interfaces_network
            cleanup_interface_dns_backup
            return
        fi
        if wait_for_new_ipv4 "$INTERFACE" "$retained_cidr" 15; then
            if [ -n "$retained_cidr" ]; then
                echo -e "${GREEN}已切换为 DHCP 模式并获取到新的 IPv4 地址，旧静态地址 $retained_cidr 仍保留。${NC}"
            else
                echo -e "${GREEN}已切换为 DHCP 模式并获取到 IPv4 地址。${NC}"
            fi
        else
            if [ -n "$retained_cidr" ]; then
                echo -e "${YELLOW}已应用 DHCP 配置并保留旧静态地址 $retained_cidr，但 15 秒内尚未获取到新的 DHCP IPv4 地址。${NC}"
            else
                echo -e "${YELLOW}已应用 DHCP 配置，但 15 秒内尚未获取 IPv4 地址，请检查网线和 DHCP 服务。${NC}"
            fi
            log "DHCP 配置已应用，但等待 15 秒后仍未检测到新的 IPv4 地址"
        fi
        if set_default_route_source_from_dhcp "$INTERFACE"; then
            echo -e "${GREEN}已将 DHCP 地址固定为 $INTERFACE 的默认路由源地址。${NC}"
        else
            echo -e "${YELLOW}DHCP 配置已应用，但暂未成功固定默认路由源地址，将继续由接口钩子处理。${NC}"
        fi
        show_current_ipv4_addresses "$INTERFACE"
        cleanup_interface_dns_backup
    }

    show_network_config_interfaces() {
        log "用户查看当前网络配置"
        echo -e "${YELLOW}当前网络配置:${NC}"
        ip addr show "$INTERFACE" | grep "inet "
        echo
        echo -e "${YELLOW}默认网关:${NC}"
        ip route show default
        echo
        echo -e "${YELLOW}DNS 服务器:${NC}"
        grep 'nameserver' /etc/resolv.conf
    }

    menu_loop "interfaces" set_if_static set_if_dhcp show_network_config_interfaces

elif [ "$NET_MODE" = "netplan" ]; then
    log "检测到 Netplan 配置，使用 Netplan 模式"
    echo "=============================="
    echo "         网络配置工具"
    echo "=============================="
    CONFIG_FILE="$NETPLAN_CONFIG_FILE"
    if [ -z "$CONFIG_FILE" ]; then
        echo -e "${RED}未找到包含网卡 $IFACE 的 Netplan 配置文件，程序退出。${NC}"
        log "未找到包含网卡 $IFACE 的 Netplan 配置文件，退出"
        exit 1
    fi

    INTERFACE="$IFACE"
    echo -e "${YELLOW}检测到的网络接口是: $INTERFACE，配置文件: $CONFIG_FILE${NC}"

    backup_netplan() {
        local backup_file
        backup_file="${CONFIG_FILE}.bak-$(date +%Y%m%d-%H%M%S)-$$"
        if ! sudo cp -p "$CONFIG_FILE" "$backup_file"; then
            log "备份 Netplan 配置失败: $CONFIG_FILE"
            return 1
        fi
        log "Netplan配置已备份到 $backup_file"
        printf '%s\n' "$backup_file"
    }

    update_netplan_config() {
        local mode="$1"
        local ip_cidr="$2"
        local gateway="$3"
        local dns_servers="$4"

        if ! ensure_netplan_python; then
            return 1
        fi

        if ! sudo "$NETPLAN_PYTHON" - "$CONFIG_FILE" "$INTERFACE" "$mode" "$ip_cidr" "$gateway" "$dns_servers" <<'PY'
import fnmatch
import ipaddress
import os
import sys
import tempfile
import yaml

config_path, iface, mode, ip_cidr, gateway, dns_text = sys.argv[1:7]

def matches_interface(key, config):
    if key == iface:
        return True
    match = config.get("match") if isinstance(config, dict) else None
    if not isinstance(match, dict):
        return False
    patterns = match.get("name")
    if isinstance(patterns, str):
        patterns = [patterns]
    if not isinstance(patterns, list):
        return False
    return any(isinstance(pattern, str) and fnmatch.fnmatchcase(iface, pattern) for pattern in patterns)

def is_ipv4_cidr(value):
    if not isinstance(value, str):
        return False
    try:
        return isinstance(ipaddress.ip_interface(value).ip, ipaddress.IPv4Address)
    except ValueError:
        return False

def is_ipv4_default_route(route):
    return isinstance(route, dict) and str(route.get("to", "")) in ("default", "0.0.0.0/0")

try:
    with open(config_path, "r", encoding="utf-8") as config_file:
        data = yaml.safe_load(config_file) or {}
except (OSError, yaml.YAMLError) as error:
    print(f"读取 Netplan 配置失败: {error}", file=sys.stderr)
    sys.exit(2)

network = data.get("network")
if not isinstance(network, dict):
    print("Netplan 配置缺少 network 节点。", file=sys.stderr)
    sys.exit(2)

selected_section = None
selected_key = None
for section_name in ("ethernets", "wifis"):
    section = network.get(section_name)
    if not isinstance(section, dict):
        continue
    for key, config in section.items():
        if matches_interface(str(key), config):
            selected_section = section
            selected_key = key

if selected_section is None or not isinstance(selected_section.get(selected_key), dict):
    print(f"Netplan 配置中未找到网卡 {iface}。", file=sys.stderr)
    sys.exit(2)

iface_config = dict(selected_section[selected_key])
iface_config.pop("gateway4", None)

existing_addresses = iface_config.get("addresses", [])
if existing_addresses is None:
    existing_addresses = []
if not isinstance(existing_addresses, list):
    print("网卡的 addresses 节点不是列表。", file=sys.stderr)
    sys.exit(2)

existing_routes = iface_config.get("routes", [])
if existing_routes is None:
    existing_routes = []
if not isinstance(existing_routes, list):
    print(f"网卡 {iface} 的 routes 节点不是列表。", file=sys.stderr)
    sys.exit(2)

existing_nameservers = iface_config.get("nameservers")
nameservers = dict(existing_nameservers) if isinstance(existing_nameservers, dict) else {}

if mode == "static":
    iface_config["dhcp4"] = False
    addresses = list(existing_addresses)
    for index, address in enumerate(addresses):
        if is_ipv4_cidr(address):
            addresses[index] = ip_cidr
            break
    else:
        addresses.insert(0, ip_cidr)
    iface_config["addresses"] = addresses

    routes = []
    updated_default_route = False
    for route in existing_routes:
        if is_ipv4_default_route(route):
            updated_route = dict(route)
            updated_route["via"] = gateway
            routes.append(updated_route)
            updated_default_route = True
        else:
            routes.append(route)
    if not updated_default_route:
        routes.insert(0, {"to": "default", "via": gateway})
    iface_config["routes"] = routes

    nameservers["addresses"] = dns_text.split()
    iface_config["nameservers"] = nameservers
else:
    iface_config["dhcp4"] = True
    if existing_addresses:
        iface_config["addresses"] = list(existing_addresses)
    else:
        iface_config.pop("addresses", None)

    routes = [route for route in existing_routes if not is_ipv4_default_route(route)]
    nameservers.pop("addresses", None)
    if routes:
        iface_config["routes"] = routes
    else:
        iface_config.pop("routes", None)
    if nameservers:
        iface_config["nameservers"] = nameservers
    else:
        iface_config.pop("nameservers", None)

selected_section[selected_key] = iface_config
config_mode = os.stat(config_path).st_mode & 0o777
temp_path = None
try:
    fd, temp_path = tempfile.mkstemp(
        prefix=f".{os.path.basename(config_path)}.",
        dir=os.path.dirname(config_path),
        text=True,
    )
    with os.fdopen(fd, "w", encoding="utf-8") as temp_file:
        yaml.safe_dump(
            data,
            temp_file,
            allow_unicode=True,
            sort_keys=False,
            default_flow_style=False,
        )
    os.chmod(temp_path, config_mode)
    os.replace(temp_path, config_path)
    temp_path = None
finally:
    if temp_path and os.path.exists(temp_path):
        os.unlink(temp_path)
PY
        then
            echo -e "${RED}更新 Netplan 配置失败，原配置未替换。${NC}"
            log "更新 Netplan 配置失败: $CONFIG_FILE"
            return 1
        fi
        log "已仅更新网卡 $INTERFACE 的 Netplan 配置: $CONFIG_FILE"
    }

    validate_netplan_config() {
        if ! run_and_log "sudo netplan generate"; then
            echo -e "${RED}netplan generate 校验失败。${NC}"
            log "netplan generate 校验失败"
            return 1
        fi
        return 0
    }

    install_netplan_dhcp_source_hooks() {
        local iface="$1"
        local source_hook="/etc/mihomo/scripts/netplan-dhcp-source-hook.sh"
        local route_helper="/etc/mihomo/scripts/dhcp-source-route.sh"
        local marker_file="/etc/mihomo/netplan-dhcp-source.iface"
        local networkd_hook="/etc/networkd-dispatcher/routable.d/90at-asst-dhcp-source"
        local service_file="/etc/systemd/system/at-asst-dhcp-source.service"
        local timer_file="/etc/systemd/system/at-asst-dhcp-source.timer"

        if [ ! -f "$source_hook" ] || [ ! -f "$route_helper" ]; then
            log "缺少 Netplan DHCP 源地址钩子文件"
            return 1
        fi
        if ! sudo mkdir -p /etc/mihomo /etc/systemd/system; then
            log "创建 Netplan DHCP 源地址钩子目录失败"
            return 1
        fi
        if ! printf '%s\n' "$iface" | sudo tee "$marker_file" > /dev/null; then
            log "写入 Netplan DHCP 保留接口标记失败"
            return 1
        fi
        if ! sudo mkdir -p /etc/networkd-dispatcher/routable.d; then
            log "创建 networkd-dispatcher 钩子目录失败"
            return 1
        fi
        if ! sudo cp "$source_hook" "$networkd_hook" || ! sudo chmod 755 "$networkd_hook"; then
            log "安装 networkd-dispatcher DHCP 源地址钩子失败"
            return 1
        fi
        if ! sudo tee "$service_file" > /dev/null <<'EOF'
[Unit]
Description=Set ATAsst DHCP address as the default route source
After=systemd-networkd.service network-online.target

[Service]
Type=oneshot
ExecStart=/bin/sh /etc/mihomo/scripts/netplan-dhcp-source-hook.sh
EOF
        then
            log "写入 at-asst-dhcp-source 服务失败"
            return 1
        fi
        if ! sudo tee "$timer_file" > /dev/null <<'EOF'
[Unit]
Description=Keep ATAsst DHCP address as the default route source

[Timer]
OnBootSec=15s
OnUnitActiveSec=60s
AccuracySec=5s
Unit=at-asst-dhcp-source.service

[Install]
WantedBy=timers.target
EOF
        then
            log "写入 at-asst-dhcp-source 定时器失败"
            return 1
        fi
        if command -v systemctl >/dev/null 2>&1; then
            sudo systemctl daemon-reload 2>/dev/null || true
            if ! sudo systemctl enable --now at-asst-dhcp-source.timer; then
                log "启用 at-asst-dhcp-source 定时器失败"
                return 1
            fi
        fi
        return 0
    }

    clear_netplan_dhcp_source_hooks() {
        local marker_file="/etc/mihomo/netplan-dhcp-source.iface"
        local networkd_hook="/etc/networkd-dispatcher/routable.d/90at-asst-dhcp-source"
        local service_file="/etc/systemd/system/at-asst-dhcp-source.service"
        local timer_file="/etc/systemd/system/at-asst-dhcp-source.timer"

        if command -v systemctl >/dev/null 2>&1; then
            sudo systemctl disable --now at-asst-dhcp-source.timer >/dev/null 2>&1 || true
            sudo systemctl stop at-asst-dhcp-source.service >/dev/null 2>&1 || true
        fi
        sudo rm -f \
            "$marker_file" \
            "$networkd_hook" \
            "$service_file" \
            "$timer_file" 2>/dev/null || true
        if command -v systemctl >/dev/null 2>&1; then
            sudo systemctl daemon-reload >/dev/null 2>&1 || true
        fi
        log "已停止并清理 Netplan DHCP 源地址辅助服务"
    }

    netplan_target_uses_dhcp() {
        ensure_netplan_python || return 2

        sudo "$NETPLAN_PYTHON" - "$CONFIG_FILE" "$INTERFACE" <<'PY'
import fnmatch
import sys

import yaml

config_path, iface = sys.argv[1:3]


def matches_interface(key, config):
    if key == iface:
        return True
    match = config.get("match") if isinstance(config, dict) else None
    if not isinstance(match, dict):
        return False
    patterns = match.get("name")
    if isinstance(patterns, str):
        patterns = [patterns]
    if not isinstance(patterns, list):
        return False
    return any(
        isinstance(pattern, str) and fnmatch.fnmatchcase(iface, pattern)
        for pattern in patterns
    )


try:
    with open(config_path, "r", encoding="utf-8") as config_file:
        data = yaml.safe_load(config_file) or {}
except (OSError, yaml.YAMLError):
    sys.exit(2)

network = data.get("network") if isinstance(data, dict) else None
if not isinstance(network, dict):
    sys.exit(2)

selected = None
for section_name in ("ethernets", "wifis"):
    section = network.get(section_name)
    if not isinstance(section, dict):
        continue
    for key, config in section.items():
        if matches_interface(str(key), config):
            selected = config

if not isinstance(selected, dict):
    sys.exit(2)

dhcp4 = selected.get("dhcp4", False)
if isinstance(dhcp4, str):
    dhcp4 = dhcp4.strip().lower() in ("true", "yes", "on", "1")
sys.exit(0 if bool(dhcp4) else 1)
PY
    }

    sync_netplan_dhcp_source_hooks() {
        local dhcp_status

        netplan_target_uses_dhcp
        dhcp_status=$?
        if [ "$dhcp_status" -eq 0 ]; then
            install_netplan_dhcp_source_hooks "$INTERFACE"
        elif [ "$dhcp_status" -eq 1 ]; then
            clear_netplan_dhcp_source_hooks
        else
            log "无法判断 $INTERFACE 当前是否启用 DHCP，未调整源地址辅助服务"
            return 1
        fi
    }

    prepare_netplan_target() {
        if ! refresh_netplan_config_file "$INTERFACE"; then
            echo -e "${RED}未找到 $INTERFACE 的有效 Netplan 配置。${NC}"
            log "未找到 $INTERFACE 的有效 Netplan 配置"
            return 1
        fi
        CONFIG_FILE="$NETPLAN_CONFIG_FILE"
        echo -e "${YELLOW}将更新 Netplan 配置文件：$CONFIG_FILE${NC}"
        if ! confirm_netplan_target; then
            echo "已取消修改。"
            return 1
        fi
        return 0
    }

    restore_netplan() {
        local backup="$1"
        if [ -f "$backup" ]; then
            if ! sudo cp -p "$backup" "$CONFIG_FILE"; then
                echo -e "${RED}恢复备份文件失败，请手动检查 $CONFIG_FILE。${NC}"
                log "恢复 Netplan 配置文件失败: $backup"
                return 1
            fi
            log "恢复 Netplan 配置文件自备份 $backup"
            if ! run_and_log "sudo netplan generate"; then
                echo -e "${RED}恢复后配置校验失败，请手动检查。${NC}"
                log "恢复后 netplan generate 校验失败"
                return 1
            fi
            if run_and_log "sudo netplan apply"; then
                echo -e "${GREEN}已成功恢复并应用备份配置。${NC}"
                log "恢复并应用备份配置成功"
                sync_netplan_dhcp_source_hooks || true
            else
                echo -e "${RED}恢复后应用配置失败，请手动检查。${NC}"
                log "恢复后应用配置失败"
                return 1
            fi
        else
            echo -e "${RED}备份文件不存在，无法恢复。${NC}"
            log "备份文件不存在，恢复失败"
        fi
    }

    set_netplan_static() {
        read -rp "请输入静态 IP 地址（带CIDR，例如 192.168.1.100/24）: " IP_CIDR
        if ! is_ipv4_cidr "$IP_CIDR"; then
            echo -e "${RED}静态 IP 必须为合法的 IPv4 CIDR，例如 192.168.1.100/24。${NC}"
            return
        fi
        read -rp "请输入网关地址: " GATEWAY
        if ! is_ipv4_address "$GATEWAY"; then
            echo -e "${RED}网关地址格式不正确。${NC}"
            return
        fi
        read -rp "请输入 DNS 服务器地址 (多个用空格分隔): " DNS_SERVERS
        log "用户选择设置静态 IP: IP=$IP_CIDR GATEWAY=$GATEWAY DNS=$DNS_SERVERS"

        if ! prepare_netplan_target; then
            return
        fi
        if ! BACKUP_FILE=$(backup_netplan); then
            echo -e "${RED}备份 Netplan 配置失败，未修改配置。${NC}"
            return
        fi
        echo "提示：Netplan YAML 会由 YAML 解析器重新格式化，原文件已备份到 $BACKUP_FILE"
        if ! update_netplan_config static "$IP_CIDR" "$GATEWAY" "$DNS_SERVERS"; then
            return
        fi
        if ! validate_netplan_config; then
            echo -e "${RED}配置校验失败，正在恢复备份...${NC}"
            restore_netplan "$BACKUP_FILE"
            return
        fi

        if ! sudo netplan try --timeout 15; then
            echo -e "${RED}配置验证失败，正在恢复备份...${NC}"
            log "netplan try 验证失败，恢复备份"
            restore_netplan "$BACKUP_FILE"
            return
        fi

        if run_and_log "sudo netplan apply"; then
            if verify_static_interface "$INTERFACE" "${IP_CIDR%/*}" "$GATEWAY" "$DNS_SERVERS"; then
                echo -e "${GREEN}静态 IP 配置已应用并核验！${NC}"
                clear_netplan_dhcp_source_hooks
            else
                echo -e "${RED}应用后核验失败，正在恢复备份...${NC}"
                log "Netplan 静态配置应用后核验失败: IP=$IP_CIDR GATEWAY=$GATEWAY DNS=$DNS_SERVERS"
                restore_netplan "$BACKUP_FILE"
            fi
        else
            echo -e "${RED}应用配置失败，正在恢复备份...${NC}"
            log "netplan apply 失败，恢复备份"
            restore_netplan "$BACKUP_FILE"
        fi
    }

    set_netplan_dhcp() {
        local previous_addresses

        log "用户选择切换为 DHCP 模式"

        if ! prepare_netplan_target; then
            return
        fi
        if ! BACKUP_FILE=$(backup_netplan); then
            echo -e "${RED}备份 Netplan 配置失败，未修改配置。${NC}"
            return
        fi
        echo "提示：Netplan YAML 会由 YAML 解析器重新格式化，原文件已备份到 $BACKUP_FILE"
        previous_addresses=$(get_current_ipv4_cidrs "$INTERFACE")
        if ! update_netplan_config dhcp "" "" ""; then
            return
        fi
        if ! validate_netplan_config; then
            echo -e "${RED}配置校验失败，正在恢复备份...${NC}"
            restore_netplan "$BACKUP_FILE"
            return
        fi

        if run_and_log "sudo netplan apply"; then
            if install_netplan_dhcp_source_hooks "$INTERFACE"; then
                echo -e "${GREEN}已安装 Netplan/networkd DHCP 源地址稳定钩子。${NC}"
            else
                echo -e "${YELLOW}Netplan DHCP 源地址钩子安装失败，将先执行一次当前连接修复。${NC}"
            fi
            if wait_for_new_ipv4 "$INTERFACE" "$previous_addresses" 15; then
                echo -e "${GREEN}已切换为 DHCP 模式并获取到新的 IPv4 地址，原静态地址继续保留。${NC}"
            else
                echo -e "${YELLOW}已应用 DHCP 配置并保留原静态地址，但 15 秒内尚未获取到新的 IPv4 地址。${NC}"
                log "Netplan DHCP 配置已应用，保留原地址，但等待 15 秒后仍未检测到新 IPv4 地址"
            fi
            if set_default_route_source_from_dhcp "$INTERFACE"; then
                echo -e "${GREEN}已将 DHCP 地址固定为 $INTERFACE 的默认路由源地址。${NC}"
            else
                echo -e "${YELLOW}DHCP 配置已应用，但暂未成功固定默认路由源地址，将继续由 Netplan 钩子处理。${NC}"
            fi
            show_current_ipv4_addresses "$INTERFACE"
        else
            echo -e "${RED}应用配置失败，正在恢复备份...${NC}"
            log "netplan apply 失败，恢复备份"
            restore_netplan "$BACKUP_FILE"
        fi
    }

    show_network_config_netplan() {
        log "用户查看当前网络配置"
        show_network_config "netplan" "$INTERFACE"
    }

    restore_latest_backup() {
        log "用户选择恢复最近备份"
        LATEST_BACKUP=$(find "$(dirname "$CONFIG_FILE")" -maxdepth 1 -type f -name "$(basename "$CONFIG_FILE").bak-*" -printf '%T@ %p\n' 2>/dev/null | sort -nr | head -n1 | cut -d' ' -f2-)
        if [ -z "$LATEST_BACKUP" ]; then
            echo -e "${RED}未找到备份文件，无法恢复。${NC}"
            log "未找到备份文件，恢复失败"
        else
            echo "恢复备份文件：$LATEST_BACKUP ? [y/N]"
            read -r confirm
            if [[ "$confirm" =~ ^[Yy]$ ]]; then
                restore_netplan "$LATEST_BACKUP"
            else
                echo "取消恢复备份。"
                log "用户取消恢复备份"
            fi
        fi
    }

    menu_loop "netplan" set_netplan_static set_netplan_dhcp show_network_config_netplan "恢复最近备份:restore_latest_backup"

elif [ "$NET_MODE" = "nmcli" ]; then

    log "检测到 NetworkManager 管理模式"

    echo "=============================="
    echo "          网络配置工具"
    echo "=============================="
    CON_NAME=$(nmcli -t -f NAME,DEVICE con show --active | grep ":$IFACE$" | cut -d':' -f1 | head -n1)

    if [ -z "$CON_NAME" ]; then
        CON_NAME=$(nmcli -t -f NAME,DEVICE con show | grep ":$IFACE$" | cut -d':' -f1 | head -n1)
    fi

    if [ -z "$CON_NAME" ]; then
        echo "⚠️ 未自动检测到 $IFACE 的连接配置"
        echo "请从下面的列表中输入完整的连接名称（注意空格和大小写）："
        sudo nmcli --color yes con show | tee -a "$LOG_FILE"
        read -rp "连接名称: " CON_NAME

        if ! sudo nmcli con show "$CON_NAME" &>/dev/null; then
            echo "❌ 连接 '$CON_NAME' 不存在，退出脚本"
            log "用户输入连接 '$CON_NAME' 不存在，退出"
            exit 1
        fi
    fi

    echo ">>> 将使用连接：$CON_NAME"
    log "将使用连接: $CON_NAME"
    echo ">>> 关联网卡：$IFACE"
    log "将操作网卡: $IFACE"
    echo


    if ! systemctl is-active --quiet NetworkManager; then
        echo "⚠️ NetworkManager 未运行，正在启动..."
        log "NetworkManager 未运行，尝试启动"
        run_and_log "sudo systemctl start NetworkManager"
        sleep 2
    fi

    echo ">>> 正在查找网络连接..."
    echo "可用的网络连接列表："
    sudo nmcli --color yes con show | tee -a "$LOG_FILE"
    echo

    run_nmcli() {
        local output

        log "CMD: nmcli $*"
        if output=$(sudo env LC_ALL=C nmcli "$@" 2>&1); then
            if [ -n "$output" ]; then
                log "OK: $output"
            else
                log "OK"
            fi
            return 0
        fi
        log "ERROR: $output"
        return 1
    }

    get_nm_connection_value() {
        local connection="$1"
        local field="$2"

        sudo env LC_ALL=C nmcli -g "$field" con show "$connection" 2>/dev/null |
            awk 'NR == 1 { value = $0; next } { value = value "," $0 } END { print value }'
    }

    NM_BACKUP_METHOD=""
    NM_BACKUP_ADDRESSES=""
    NM_BACKUP_GATEWAY=""
    NM_BACKUP_NEVER_DEFAULT=""
    NM_BACKUP_DNS=""
    NM_BACKUP_IGNORE_AUTO_DNS=""
    NM_BACKUP_AUTOCONNECT=""

    backup_nm_connection() {
        local connection="$1"

        NM_BACKUP_METHOD=$(get_nm_connection_value "$connection" ipv4.method)
        NM_BACKUP_ADDRESSES=$(get_nm_connection_value "$connection" ipv4.addresses)
        NM_BACKUP_GATEWAY=$(get_nm_connection_value "$connection" ipv4.gateway)
        NM_BACKUP_NEVER_DEFAULT=$(get_nm_connection_value "$connection" ipv4.never-default)
        NM_BACKUP_DNS=$(get_nm_connection_value "$connection" ipv4.dns)
        NM_BACKUP_IGNORE_AUTO_DNS=$(get_nm_connection_value "$connection" ipv4.ignore-auto-dns)
        NM_BACKUP_AUTOCONNECT=$(get_nm_connection_value "$connection" connection.autoconnect)

        if [ -z "$NM_BACKUP_METHOD" ]; then
            log "备份 NetworkManager 连接失败: $connection"
            return 1
        fi
        log "已备份 NetworkManager 连接配置: $connection"
    }

    restore_nm_connection() {
        local restored=true

        if ! run_nmcli con mod "$CON_NAME" \
            ipv4.method "$NM_BACKUP_METHOD" \
            ipv4.addresses "$NM_BACKUP_ADDRESSES" \
            ipv4.gateway "$NM_BACKUP_GATEWAY" \
            ipv4.never-default "$NM_BACKUP_NEVER_DEFAULT" \
            ipv4.dns "$NM_BACKUP_DNS" \
            ipv4.ignore-auto-dns "$NM_BACKUP_IGNORE_AUTO_DNS" \
            connection.autoconnect "$NM_BACKUP_AUTOCONNECT"; then
            restored=false
        fi
        if ! run_nmcli con down "$CON_NAME"; then
            log "回滚时连接当前可能未激活: $CON_NAME"
        fi
        sleep 1
        if ! run_nmcli con up "$CON_NAME"; then
            restored=false
        fi
        [ "$restored" = "true" ]
    }

    rollback_nm_connection() {
        echo -e "${RED}配置应用失败，正在恢复原配置...${NC}"
        log "NetworkManager 配置应用失败，开始回滚: $CON_NAME"
        if restore_nm_connection; then
            echo -e "${GREEN}已恢复原配置并重新启用连接。${NC}"
            log "NetworkManager 连接配置回滚成功: $CON_NAME"
        else
            echo -e "${RED}回滚或重新启用连接失败，请手动检查 $CON_NAME。${NC}"
            log "NetworkManager 连接配置回滚失败: $CON_NAME"
        fi
        show_network_config "nmcli" "$IFACE" "$CON_NAME"
    }

    install_nm_dhcp_source_hook() {
        local connection_uuid="$1"
        local source_hook="/etc/mihomo/scripts/nm-dhcp-source-hook.sh"
        local route_helper="/etc/mihomo/scripts/dhcp-source-route.sh"
        local dispatcher_hook="/etc/NetworkManager/dispatcher.d/90at-asst-dhcp-source"
        local marker_file="/etc/mihomo/nm-dhcp-retained.uuid"

        if [ -z "$connection_uuid" ] || [ ! -f "$source_hook" ] || [ ! -f "$route_helper" ]; then
            log "安装 DHCP 源地址钩子失败: UUID=$connection_uuid hook=$source_hook"
            return 1
        fi
        if ! sudo mkdir -p /etc/mihomo /etc/NetworkManager/dispatcher.d; then
            return 1
        fi
        if ! sudo cp "$source_hook" "$dispatcher_hook" ||
            ! sudo chmod 755 "$dispatcher_hook"; then
            return 1
        fi
        if ! printf '%s\n' "$connection_uuid" | sudo tee "$marker_file" > /dev/null; then
            return 1
        fi
        log "已安装 NetworkManager DHCP 源地址钩子: UUID=$connection_uuid"
    }

    clear_nm_dhcp_source_hook() {
        local marker_file="/etc/mihomo/nm-dhcp-retained.uuid"
        local dispatcher_hook="/etc/NetworkManager/dispatcher.d/90at-asst-dhcp-source"

        sudo rm -f "$marker_file" "$dispatcher_hook" 2>/dev/null || true
        log "已清除 NetworkManager DHCP 保留地址标记和钩子"
    }

    set_nmcli_static() {
        local ip_cidr
        local dns_param
        local apply_now

        echo ">>> 设置静态 IP 模式"
        read -rp "请输入新的IP地址（例如 192.168.1.100）: " IP_ADDR
        read -rp "请输入子网掩码CIDR（例如 24 表示255.255.255.0）: " MASK
        read -rp "请输入网关地址（例如 192.168.1.1）: " GATEWAY
        read -rp "请输入主DNS（例如 223.5.5.5）: " DNS1
        read -rp "请输入备用DNS（可留空）: " DNS2

        ip_cidr="${IP_ADDR}/${MASK}"
        if ! is_ipv4_cidr "$ip_cidr"; then
            echo -e "${RED}IPv4 地址或 CIDR 掩码格式不正确。${NC}"
            return
        fi
        if ! is_ipv4_address "$GATEWAY"; then
            echo -e "${RED}网关地址格式不正确。${NC}"
            return
        fi
        if [ -n "$DNS1" ] && ! is_ipv4_address "$DNS1"; then
            echo -e "${RED}主 DNS 地址格式不正确。${NC}"
            return
        fi
        if [ -n "$DNS2" ] && ! is_ipv4_address "$DNS2"; then
            echo -e "${RED}备用 DNS 地址格式不正确。${NC}"
            return
        fi

        log "设置静态IP: IP=$ip_cidr GATEWAY=$GATEWAY DNS1=$DNS1 DNS2=$DNS2"

        echo
        echo ">>> 正在应用静态IP配置..."

        dns_param="$DNS1"
        if [ -n "$DNS2" ]; then
            if [ -n "$dns_param" ]; then
                dns_param="${dns_param} ${DNS2}"
            else
                dns_param="$DNS2"
            fi
        fi

        if ! backup_nm_connection "$CON_NAME"; then
            echo -e "${RED}备份当前连接配置失败，未修改连接。${NC}"
            return
        fi
        if ! run_nmcli con mod "$CON_NAME" \
            ipv4.method manual \
            ipv4.addresses "$ip_cidr" \
            ipv4.gateway "$GATEWAY" \
            ipv4.never-default no \
            ipv4.dns "$dns_param" \
            ipv4.ignore-auto-dns yes \
            connection.autoconnect yes; then
            echo -e "${RED}保存静态 IP 配置失败，原连接配置未替换。${NC}"
            log "静态IP保存失败: $ip_cidr"
            return
        fi

        echo "✅ 静态 IP 配置已保存。"
        read -rp "是否立即应用配置？[y/N]: " apply_now
        if [[ ! "$apply_now" =~ ^[Yy]$ ]]; then
            echo "ℹ️ 配置已保存，但未立即应用"
            log "配置已保存但未立即应用: $CON_NAME"
            return
        fi

        echo ">>> 正在重新启用网络连接..."
        log "已修改连接配置，尝试下线再上线连接: $CON_NAME"
        if ! run_nmcli con down "$CON_NAME"; then
            log "连接当前可能未激活，继续尝试启用: $CON_NAME"
        fi
        sleep 1
        if ! run_nmcli con up "$CON_NAME"; then
            rollback_nm_connection
            return
        fi
        if ! verify_static_interface "$IFACE" "$IP_ADDR" "$GATEWAY" "$dns_param"; then
            echo -e "${RED}应用后核验失败，正在恢复原配置...${NC}"
            log "NetworkManager 静态配置应用后核验失败: IP=$ip_cidr GATEWAY=$GATEWAY DNS=$dns_param"
            rollback_nm_connection
            return
        fi

        clear_nm_dhcp_source_hook
        echo
        echo -e "${GREEN}✅ 静态 IP 配置已应用并核验完成！${NC}"
        show_network_config "nmcli" "$IFACE" "$CON_NAME"
        log "静态IP设置完成并核验通过"
    }

    set_nmcli_dhcp() {
        local retained_address
        local connection_uuid
        local previous_marker
        local apply_now
        local got_new_ipv4=false

        echo ">>> 正在切换为 DHCP 模式..."
        log "切换为 DHCP 模式"
        previous_marker=$(sudo cat /etc/mihomo/nm-dhcp-retained.uuid 2>/dev/null || true)
        retained_address=$(sudo nmcli -g ipv4.addresses con show "$CON_NAME" 2>/dev/null | head -n1)
        retained_address="${retained_address%%,*}"
        retained_address=$(printf '%s' "$retained_address" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
        if ! is_ipv4_cidr "$retained_address"; then
            retained_address=$(get_current_ipv4_cidrs "$IFACE" | head -n1)
        fi
        if is_ipv4_cidr "$retained_address"; then
            echo -e "${YELLOW}将保留原静态地址：$retained_address（仅保留地址，默认网关由 DHCP 提供）${NC}"
            log "NetworkManager 切换 DHCP 后保留地址: $retained_address"
        else
            retained_address=""
        fi

        if ! backup_nm_connection "$CON_NAME"; then
            echo -e "${RED}备份当前连接配置失败，未切换 DHCP。${NC}"
            return
        fi
        if ! run_nmcli con mod "$CON_NAME" \
            ipv4.method auto \
            ipv4.addresses "$retained_address" \
            ipv4.gateway "" \
            ipv4.never-default no \
            ipv4.dns "" \
            ipv4.ignore-auto-dns no \
            connection.autoconnect yes; then
            echo -e "${RED}保存 DHCP 配置失败，原连接配置未替换。${NC}"
            log "切换为 DHCP 失败"
            return
        fi

        if [ -n "$retained_address" ]; then
            connection_uuid=$(sudo nmcli -g connection.uuid con show "$CON_NAME" 2>/dev/null | head -n1 | tr -d '[:space:]')
            if ! install_nm_dhcp_source_hook "$connection_uuid"; then
                echo -e "${YELLOW}警告：未能安装 DHCP 源地址钩子，重连后可能继续使用旧静态地址访问外网。${NC}"
            fi
        else
            clear_nm_dhcp_source_hook
        fi

        echo "✅ DHCP 配置已保存。"
        read -rp "是否立即应用 DHCP 配置？[y/N]: " apply_now
        if [[ ! "$apply_now" =~ ^[Yy]$ ]]; then
            echo "ℹ️ DHCP 配置已保存，但未立即应用"
            log "DHCP 配置已保存但未立即应用: $CON_NAME"
            return
        fi

        if ! run_nmcli con down "$CON_NAME"; then
            log "连接当前可能未激活，继续尝试启用: $CON_NAME"
        fi
        sleep 1
        if ! run_nmcli con up "$CON_NAME"; then
            rollback_nm_connection
            if [ -n "$previous_marker" ]; then
                install_nm_dhcp_source_hook "$previous_marker" || true
                set_default_route_source_from_dhcp "$IFACE" || true
            else
                clear_nm_dhcp_source_hook
            fi
            return
        fi

        if wait_for_new_ipv4 "$IFACE" "$retained_address" 15; then
            got_new_ipv4=true
            if [ -n "$retained_address" ]; then
                echo -e "${GREEN}已获取新的 DHCP 地址，原静态地址 $retained_address 仍保留。${NC}"
            fi
        else
            echo -e "${YELLOW}DHCP 配置已应用，但 15 秒内尚未检测到新的 IPv4 地址。${NC}"
            log "NetworkManager DHCP 配置已应用但尚未获取新地址: $CON_NAME"
        fi
        if [ -n "$retained_address" ]; then
            if set_default_route_source_from_dhcp "$IFACE"; then
                echo -e "${GREEN}已固定默认路由使用 DHCP 地址作为出站源地址。${NC}"
            else
                echo -e "${YELLOW}警告：未能固定默认路由源地址，将继续由 NetworkManager 钩子处理。${NC}"
            fi
        fi

        echo
        if [ "$got_new_ipv4" = "true" ]; then
            echo -e "${GREEN}✅ 已切换为 DHCP 模式并核验网络信息。${NC}"
            log "切换为 DHCP 完成，显示当前网络信息"
        else
            echo -e "${YELLOW}⚠️ DHCP 配置已应用，但尚未确认新的 IPv4 地址。${NC}"
        fi
        show_current_ipv4_addresses "$IFACE"
        show_network_config "nmcli" "$IFACE" "$CON_NAME"
    }

    show_network_config_nmcli() {
        echo ">>> 当前网络配置如下："
        show_network_config "nmcli" "$IFACE" "$CON_NAME"
    }

    activate_saved_connection() {
        echo ">>> 正在应用并启动已保存的网络配置：$CON_NAME"
        log "用户手动激活连接: $CON_NAME"

        echo -e "${YELLOW}提示：该操作会立即启用当前网卡配置，可能导致网络中断或 IP 变化。${NC}"
        read -rp "确认继续？[y/N]: " CONFIRM_APPLY

        if [[ ! "$CONFIRM_APPLY" =~ ^[Yy]$ ]]; then
            echo "已取消应用网络配置。"
            log "用户取消应用网络配置: $CON_NAME"
            echo
            return
        fi

        if run_and_log "sudo nmcli con up \"${CON_NAME}\""; then
            echo
            echo -e "${GREEN}✅ 已成功应用并启动网络配置！${NC}"
            sleep 2
            show_network_config "nmcli" "$IFACE" "$CON_NAME"
        else
            echo -e "${RED}❌ 连接激活失败，请检查网线或配置${NC}"
            log "连接激活失败: $CON_NAME"
        fi

        echo
    }

    restore_lan_default() {
        if [[ "$ROLE" != "LAN" ]]; then
            echo -e "${RED}⚠️ 当前接口不是 LAN，禁止执行恢复默认配置。${NC}"
            log "禁止对非LAN接口执行恢复默认配置: $IFACE [$ROLE]"
            echo
            return
        fi

        echo -e "${YELLOW}>>> 正在恢复 LAN 管理口默认配置...${NC}"
        echo "默认配置："
        echo "IP: 未分配"
        echo "网关: 无"
        echo "DNS: 无"
        echo

        read -rp "确认恢复默认 LAN 配置？[y/N]: " CONFIRM_RESET

        if [[ ! "$CONFIRM_RESET" =~ ^[Yy]$ ]]; then
            echo "已取消恢复默认配置。"
            log "用户取消恢复默认LAN配置: $CON_NAME"
            echo
            return
        fi

        if run_and_log "sudo nmcli con mod \"${CON_NAME}\" \
            ipv4.method disabled \
            ipv4.addresses \"\" \
            ipv4.gateway \"\" \
            ipv4.never-default yes \
            ipv4.dns \"\" \
            ipv4.ignore-auto-dns yes \
            connection.autoconnect yes"; then

            echo
            echo -e "${GREEN}✅ 已恢复 LAN 默认配置！${NC}"
            echo
            read -rp "是否立即应用配置？[y/N]: " APPLY_DEFAULT

            if [[ "$APPLY_DEFAULT" =~ ^[Yy]$ ]]; then
                run_and_log "sudo nmcli con down \"${CON_NAME}\""
                sleep 1
                run_and_log "sudo nmcli con up \"${CON_NAME}\""
            else
                echo "ℹ️ 配置已保存，但未立即应用"
            fi

            echo
            show_network_config "nmcli" "$IFACE" "$CON_NAME"
            log "已恢复LAN默认配置: $CON_NAME"
        else
            echo -e "${RED}❌ 恢复默认配置失败${NC}"
            log "恢复LAN默认配置失败: $CON_NAME"
        fi

        echo
    }

    rebuild_lan_connection() {
        if [[ "$ROLE" != "LAN" ]]; then
            echo -e "${RED}⚠️ 当前接口不是 LAN，禁止执行救灾重建。${NC}"
            log "禁止对非LAN接口执行救灾重建: $IFACE [$ROLE]"
            echo
            return
        fi

        echo -e "${RED}⚠️ 救灾模式：将删除当前网络连接并重新创建。${NC}"
        echo "可能导致："
        echo "- connection 名称变化"
        echo "- IP 配置丢失"
        echo "- 网络短暂中断"
        echo

        read -rp "请输入 RESET 确认执行救灾重建: " DISASTER_CONFIRM

        if [[ "$DISASTER_CONFIRM" != "RESET" ]]; then
            echo "已取消救灾重建。"
            log "用户取消LAN救灾重建: $CON_NAME"
            echo
            return
        fi

        OLD_CON_NAME="$CON_NAME"
        NEW_CON_NAME=""

        WAN_IFACE=$(ip route show default 2>/dev/null | awk '/default/ {for(i=1;i<=NF;i++) if($i=="dev") print $(i+1)}' | head -n1)
        WAN_CON_NAME=$(nmcli -t -f NAME,DEVICE con show | grep ":$WAN_IFACE$" | cut -d':' -f1 | head -n1)

        if [[ -n "$WAN_CON_NAME" ]]; then
            echo "检测到当前 WAN 连接：$WAN_CON_NAME ($WAN_IFACE)"
            echo "救灾模式仅会操作 LAN，不会修改 WAN 配置。"
            log "检测到WAN连接，保护WAN配置: $WAN_CON_NAME [$WAN_IFACE]"
        fi

        if [[ "$OLD_CON_NAME" == "$WAN_CON_NAME" ]]; then
            echo -e "${RED}❌ 安全保护：禁止删除当前 WAN 连接！${NC}"
            log "阻止删除WAN连接: $OLD_CON_NAME"
            echo
            return
        fi

        echo ">>> 删除旧连接配置: $OLD_CON_NAME"

        if run_and_log "sudo nmcli con delete \"${OLD_CON_NAME}\""; then
            sleep 2

            echo ">>> 尝试重新连接设备: $IFACE"

            # 先尝试自动重建
            if ! run_and_log "sudo nmcli device connect \"${IFACE}\""; then
                echo "⚠️ 自动重建失败，尝试手动创建新的 Ethernet 连接..."
                log "自动重建失败，开始手动创建连接: $IFACE"

                NEW_CON_NAME="LAN-${IFACE}"

                if run_and_log "sudo nmcli con add type ethernet ifname \"${IFACE}\" con-name \"${NEW_CON_NAME}\" autoconnect yes"; then
                    echo "✅ 已手动创建新的 LAN 连接: $NEW_CON_NAME"
                    log "手动创建LAN连接成功: $NEW_CON_NAME"
                else
                    echo -e "${RED}❌ 手动创建 LAN 连接失败${NC}"
                    log "手动创建LAN连接失败: $IFACE"
                    echo
                    return
                fi
            fi

            sleep 2

            # 如果是手动创建的新连接，直接使用该连接名称
            # 避免 LAN 未插网线(NO-CARRIER)时 DEVICE 显示为 -- 导致误判
            if [[ -n "$NEW_CON_NAME" ]]; then
                CON_NAME="$NEW_CON_NAME"
                log "使用手动创建的LAN连接: $CON_NAME"
            else
                # 自动重建成功时重新获取连接名称
                CON_NAME=$(nmcli -t -f NAME,DEVICE con show | grep ":$IFACE$" | cut -d':' -f1 | head -n1)

                if [[ -z "$CON_NAME" ]]; then
                    echo -e "${RED}❌ 未找到新生成的连接配置${NC}"
                    log "未找到新生成的连接配置: $IFACE"
                    echo
                    return
                fi
            fi

            echo -e "${GREEN}✅ LAN 网络连接已重建成功！${NC}"
            echo "新的连接名称：$CON_NAME"
            log "LAN连接重建成功: $IFACE -> $CON_NAME"

            echo
            show_network_config "nmcli" "$IFACE" "$CON_NAME"

        else
            echo -e "${RED}❌ 删除旧连接失败${NC}"
            log "删除旧LAN连接失败: $OLD_CON_NAME"
        fi

        echo
    }

    re_detect_nmcli() {
        echo ">>> 重新检测网络连接..."
        log "用户选择重新检测网络连接，重启脚本"
        exec "$0"
    }

    if [[ "$ROLE" == "LAN" ]]; then
        menu_loop "nmcli" \
            set_nmcli_static \
            set_nmcli_dhcp \
            show_network_config_nmcli \
            "应用已保存配置:activate_saved_connection" \
            "恢复 LAN 默认配置:restore_lan_default" \
            "重建 LAN 连接（救灾）:rebuild_lan_connection" \
            "重新检测网络连接:re_detect_nmcli"
    else
        menu_loop "nmcli" \
            set_nmcli_static \
            set_nmcli_dhcp \
            show_network_config_nmcli \
            "重新检测网络连接:re_detect_nmcli"
    fi

else
    echo -e "${RED}无法确定网络管理方式，当前接口: $IFACE${NC}"
    log "无法确定网络管理方式，接口: $IFACE"
    exit 1
fi
