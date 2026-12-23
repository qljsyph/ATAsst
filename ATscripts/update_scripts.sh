#!/bin/bash

BASE_URL="https://ghproxy.io/https://raw.githubusercontent.com/qljsyph/ATAsst/refs/heads/optimize/at-asst/ATscripts"
SCRIPTS_DIR="/etc/mihomo/scripts"
LOG_DIR="/var/log/ATAsst"
LOG_FILE="$LOG_DIR/AT_update.log"
STAGE_DIR=""
REPLACE_DIR=""
BACKUP_DIR=""
RETURN_TO_MENU=false
if [ "${1:-}" = "--return-to-menu" ]; then
    RETURN_TO_MENU=true
fi
clear
# 最大重试次数
MAX_RETRIES=3

# 用于输出日志
function log_message() {
    echo "$1" | tee -a "$LOG_FILE" > /dev/null
}

function curl_with_retry() {
    local url="$1"
    local retries=0
    while [ $retries -lt $MAX_RETRIES ]; do
        if result=$(curl -s "$url") && [ -n "$result" ]; then
            echo "$result"
            return 0
        fi
        log_message "curl 下载 $url 失败，正在进行第 $((retries + 1)) 次重试..."
        retries=$((retries + 1))
        sleep 2
    done
    log_message "curl 下载 $url 失败，达到最大重试次数。"
    return 1
}

function wget_with_retry() {
    local url="$1"
    local output="$2"
    local retries=0
    while [ $retries -lt $MAX_RETRIES ]; do
        if wget -O "$output" "$url" > /dev/null 2>&1; then
            return 0
        fi
        log_message "wget 下载 $url 失败，正在进行第 $((retries + 1)) 次重试..."
        retries=$((retries + 1))
        sleep 2
    done
    log_message "wget 下载 $url 失败，达到最大重试次数。"
    return 1
}

function version_is_newer() {
    local local_version="$1"
    local remote_version="$2"
    local local_rest="${local_version}."
    local remote_rest="${remote_version}."
    local local_num remote_num

    while [ -n "$local_rest" ] || [ -n "$remote_rest" ]; do
        if [[ "$local_rest" == *.* ]]; then
            local_num="${local_rest%%.*}"
            local_rest="${local_rest#*.}"
        else
            local_num=0
        fi
        if [[ "$remote_rest" == *.* ]]; then
            remote_num="${remote_rest%%.*}"
            remote_rest="${remote_rest#*.}"
        else
            remote_num=0
        fi
        if ((10#$remote_num > 10#$local_num)); then
            return 0
        elif ((10#$remote_num < 10#$local_num)); then
            return 1
        fi
    done
    return 1
}

function cleanup_staging() {
    if [ -n "$STAGE_DIR" ] && [ -d "$STAGE_DIR" ]; then
        rm -rf "$STAGE_DIR"
    fi
    if [ -n "$REPLACE_DIR" ] && sudo test -d "$REPLACE_DIR"; then
        sudo rm -rf "$REPLACE_DIR" 2>/dev/null || true
    fi
}
trap cleanup_staging EXIT

function reload_menu() {
    if [ "$RETURN_TO_MENU" = "true" ]; then
        exit 0
    fi
    exec bash "$SCRIPTS_DIR/menu.sh"
}

# 清空旧的日志文件
if [ ! -d "$LOG_DIR" ]; then
    sudo mkdir -p "$LOG_DIR" || { echo "创建日志目录失败！"; exit 1; }
fi
true > "$LOG_FILE"

log_message "===== 开始更新工具 ====="


if [ ! -d "$SCRIPTS_DIR" ]; then
    log_message "工具目录不存在，正在创建目录..."
    sudo mkdir -p "$SCRIPTS_DIR" || { log_message "创建目录失败！"; exit 1; }
fi


if [ -f "$SCRIPTS_DIR/menu.sh" ]; then
    # 优先解析 LOCAL_VERSION="x.y.z"
    local_current_version=$(grep -oE 'LOCAL_VERSION[[:space:]]*=[[:space:]]*"[0-9]+(\.[0-9]+)*"' "$SCRIPTS_DIR/menu.sh" 2>/dev/null | sed -E 's/.*"([0-9]+(\.[0-9]+)*)".*/\1/' || true)
    # 回退到解析输出的“版本:1.2.3”
    if [ -z "$local_current_version" ]; then
        local_current_version=$(grep -oE '版本:[0-9]+(\.[0-9]+)*' "$SCRIPTS_DIR/menu.sh" | head -n1 | sed -E 's/^版本://' || true)
    fi
    if [ -z "$local_current_version" ]; then
        log_message "未找到本地 menu.sh 中的版本信息，假设当前版本为 0.0.0"
        local_current_version="0.0.0"
    else
        log_message "当前本地版本：$local_current_version"
    fi
else
    log_message "未找到本地 menu.sh，假设当前版本为 0.0.0"
    local_current_version="0.0.0"
fi


log_message "获取远程版本信息..."
remote_menu=$(curl_with_retry "$BASE_URL/menu.sh") || { log_message "获取远程 menu.sh 失败，退出。"; exit 1; }

# 优先解析远端定义的 LOCAL_VERSION="x.y.z"
remote_version=$(echo "$remote_menu" | grep -oE 'LOCAL_VERSION[[:space:]]*=[[:space:]]*"[0-9]+(\.[0-9]+)*"' | sed -E 's/.*"([0-9]+(\.[0-9]+)*)".*/\1/' || true)

# 回退到解析页面显示的“版本:x.y.z”
if [ -z "$remote_version" ]; then
    remote_version=$(echo "$remote_menu" | grep -oE '版本:[0-9]+(\.[0-9]+)*' | head -n1 | sed -E 's/^版本://' || true)
fi

if [ -z "$remote_version" ]; then
    log_message "获取远程版本信息失败或解析不到版本，退出。"
    exit 1
fi

log_message "远程版本：$remote_version"


if version_is_newer "$local_current_version" "$remote_version"; then
    log_message "当前版本：$local_current_version"
    log_message "远程版本：$remote_version"
    read -r -p "发现新版本，是否更新？(y/n): " update_choice

    case "$update_choice" in
        [Yy]) ;;
        *)
            log_message "用户选择不更新，返回主菜单。"
            echo "用户选择不更新，返回主菜单。"
            cleanup_staging
            reload_menu
            ;;
    esac
else
    log_message "当前已是最新版本，无需更新。"
    echo "当前已是最新版本，无需更新。"
    cleanup_staging
    reload_menu
fi


log_message "下载更新文件..."
files=(
    "menu.sh"
    "install.sh"
    "uninstall.sh"
    "run.sh"
    "tools.sh"
    "catlog.sh"
    "update_scripts.sh"
    "reset.sh"
    "config.sh"
    "delaytest.sh"
    "ipmanager.sh"
    "nm-dhcp-source-hook.sh"
    "dhcp-source-route.sh"
    "interfaces-dhcp-source-hook.sh"
    "netplan-dhcp-source-hook.sh"
)

STAGE_DIR=$(mktemp -d "${TMPDIR:-/tmp}/at-asst-update.XXXXXX") || {
    log_message "创建下载临时目录失败！"
    exit 1
}

for file in "${files[@]}"; do
    log_message "正在下载 $file ..."
    if ! wget_with_retry "$BASE_URL/$file" "$STAGE_DIR/$file"; then
        log_message "下载 $file 失败，退出！"
        exit 1
    fi
    if [ ! -s "$STAGE_DIR/$file" ]; then
        log_message "下载的 $file 为空，退出！"
        exit 1
    fi
    if ! bash -n "$STAGE_DIR/$file"; then
        log_message "$file 语法检查失败，退出！"
        exit 1
    fi
    log_message "成功下载并校验 $file"
done


log_message "设置工具文件权限为 755 ..."
REPLACE_DIR=$(sudo mktemp -d "$(dirname "$SCRIPTS_DIR")/.scripts-new.XXXXXX") || {
    log_message "创建替换目录失败！"
    exit 1
}
if ! sudo cp -a "$SCRIPTS_DIR/." "$REPLACE_DIR/"; then
    log_message "复制现有脚本到替换目录失败！"
    exit 1
fi
if ! sudo chmod 755 "$REPLACE_DIR"; then
    log_message "设置替换目录权限失败！"
    exit 1
fi
for file in "${files[@]}"; do
    if ! sudo cp "$STAGE_DIR/$file" "$REPLACE_DIR/$file" || ! sudo chmod 755 "$REPLACE_DIR/$file"; then
        log_message "写入新版本 $file 失败！"
        exit 1
    fi
done

log_message "切换新版本目录..."
BACKUP_DIR="${SCRIPTS_DIR%/}.bak-$(date +%Y%m%d%H%M%S)-$$"
if ! sudo mv "$SCRIPTS_DIR" "$BACKUP_DIR"; then
    log_message "备份旧版本目录失败，未执行更新！"
    exit 1
fi
if ! sudo mv "$REPLACE_DIR" "$SCRIPTS_DIR"; then
    log_message "切换新版本目录失败，正在恢复旧版本..."
    if ! sudo mv "$BACKUP_DIR" "$SCRIPTS_DIR"; then
        log_message "恢复旧版本失败，请手动将 $BACKUP_DIR 移回 $SCRIPTS_DIR"
    fi
    exit 1
fi
REPLACE_DIR=""

if [ -f "/etc/mihomo/nm-dhcp-retained.uuid" ] &&
    [ -d "/etc/NetworkManager/dispatcher.d" ] &&
    [ -f "$SCRIPTS_DIR/nm-dhcp-source-hook.sh" ]; then
    if sudo cp "$SCRIPTS_DIR/nm-dhcp-source-hook.sh" "/etc/NetworkManager/dispatcher.d/90at-asst-dhcp-source" &&
        sudo chmod 755 "/etc/NetworkManager/dispatcher.d/90at-asst-dhcp-source"; then
        log_message "已刷新 NetworkManager DHCP 源地址钩子"
    else
        log_message "刷新 NetworkManager DHCP 源地址钩子失败"
    fi
fi

if [ -f "/etc/mihomo/netplan-dhcp-source.iface" ] &&
    [ -d "/etc/networkd-dispatcher/routable.d" ] &&
    [ -f "$SCRIPTS_DIR/netplan-dhcp-source-hook.sh" ]; then
    if sudo cp "$SCRIPTS_DIR/netplan-dhcp-source-hook.sh" \
        "/etc/networkd-dispatcher/routable.d/90at-asst-dhcp-source" &&
        sudo chmod 755 "/etc/networkd-dispatcher/routable.d/90at-asst-dhcp-source"; then
        log_message "已同步 Netplan/networkd DHCP 源地址钩子"
    else
        log_message "警告：同步 Netplan/networkd DHCP 源地址钩子失败，将由定时任务继续保底处理。"
    fi
fi

log_message "===== 工具更新完成 ====="
echo "工具更新完成！"

log_message "旧版本已备份到：$BACKUP_DIR"
log_message "重新加载"
cleanup_staging
reload_menu
