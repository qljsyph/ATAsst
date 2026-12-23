#!/bin/bash
LOG_DIR="/var/log/ATAsst"
SERVICE_NAME="mihomo"

function remove_mihomo_bin() {
    if [ -f "/usr/local/bin/mihomo" ]; then
        echo "正在删除核心"
        sudo rm -f /usr/local/bin/mihomo
        echo "核心已删除"
    else
        echo "核心不存在，跳过删除"
    fi
}

function remove_mihomo_service() {
    if [ -f "/etc/systemd/system/$SERVICE_NAME.service" ]; then
        echo "正在停止并禁用服务"
        sudo systemctl disable --now "$SERVICE_NAME.service" 2>/dev/null || true
        sudo rm -f "/etc/systemd/system/$SERVICE_NAME.service"
        echo "服务已停止，服务文件已删除"
        sudo systemctl daemon-reload
    else
        echo "服务文件不存在，跳过删除"
    fi
}

function remove_nm_dhcp_source_hook() {
    local hook_file="/etc/NetworkManager/dispatcher.d/90at-asst-dhcp-source"

    if [ -f "$hook_file" ]; then
        echo "正在删除 NetworkManager DHCP 源地址钩子"
        sudo rm -f "$hook_file"
    fi
}

function remove_netplan_dhcp_source_hook() {
    local networkd_hook="/etc/networkd-dispatcher/routable.d/90at-asst-dhcp-source"
    local service_file="/etc/systemd/system/at-asst-dhcp-source.service"
    local timer_file="/etc/systemd/system/at-asst-dhcp-source.timer"

    if [ -f "$timer_file" ] || [ -f "$networkd_hook" ] || [ -f "$service_file" ]; then
        echo "正在删除 Netplan/networkd DHCP 源地址钩子"
        sudo systemctl disable --now at-asst-dhcp-source.timer 2>/dev/null || true
        sudo rm -f "$networkd_hook" "$service_file" "$timer_file"
        sudo systemctl daemon-reload 2>/dev/null || true
    fi
}

function remove_mihomo_config() {
    if [ -d "/etc/mihomo" ]; then
        echo "正在删除内核配置并保留 ATAsst 脚本"
        if sudo find /etc/mihomo -mindepth 1 -maxdepth 1 ! -name scripts -exec rm -rf -- {} +; then
            echo "内核配置已删除"
        else
            echo "部分内核配置删除失败，请手动检查 /etc/mihomo"
        fi
    else
        echo "配置不存在，跳过删除"
    fi
}

function remove_AT_install_log() {
    if [ -f "$LOG_DIR/AT_install.log" ]; then
        echo "正在删除脚本安装日志"
        sudo rm -f "$LOG_DIR/AT_install.log"
        echo "日志已删除"
    else
        echo "日志不存在，跳过删除"
    fi
}

function remove_AT_update_log() {
    if [ -f "$LOG_DIR/AT_update.log" ]; then
        echo "正在删除 更新日志"
        sudo rm -f "$LOG_DIR/AT_update.log"
        echo "日志已删除"
    else
        echo "日志不存在，跳过删除"
    fi
}

function remove_mihomo_install_log() {
    if [ -f "$LOG_DIR/mihomo_install.log" ]; then
        echo "正在删除 安装日志"
        sudo rm -f "$LOG_DIR/mihomo_install.log"
        echo "日志已删除"
    else
        echo "日志不存在，跳过删除"
    fi
    if [ -f "/var/log/mihomo_install.log" ]; then
        sudo rm -f "/var/log/mihomo_install.log"
    fi
}
function remove_ipmanager_log() {
    if [ -f "$LOG_DIR/ipmanager.log" ]; then
        echo "正在删除 网络管理器日志"
        sudo rm -f "$LOG_DIR/ipmanager.log"
        echo "日志已删除"
    else
        echo "日志不存在，跳过删除"
    fi
}

function uninstall() {
    echo "正在卸载 mihomo..."

    remove_mihomo_service
    remove_nm_dhcp_source_hook
    remove_netplan_dhcp_source_hook
    remove_mihomo_bin
    remove_mihomo_config
    remove_AT_install_log
    remove_AT_update_log
    remove_mihomo_install_log
    remove_ipmanager_log

    echo "卸载完成，返回主菜单..."
}

uninstall
