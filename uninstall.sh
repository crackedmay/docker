#!/bin/bash

export LANG=en_US.UTF-8
export PATH=/bin:/sbin:/usr/bin:/usr/sbin:/usr/local/bin:/usr/local/sbin:~/bin

# 运行态 init 判定（与 xray-go.sh 保持一致）
detect_init() {
    if [ -d /run/systemd/system ] && command -v systemctl >/dev/null 2>&1; then
        local _st
        _st="$(systemctl is-system-running 2>/dev/null | head -n 1 | tr -d '[:space:]')"
        case "$_st" in
            running|degraded|starting|initializing|maintenance) echo systemd; return 0 ;;
        esac
    fi
    if [ -d /run/openrc ] && command -v rc-service >/dev/null 2>&1 && command -v rc-update >/dev/null 2>&1; then
        echo openrc; return 0
    fi
    echo none
}


green() { echo -e "\e[1;32m$1\033[0m"; }
yellow() { echo -e "\e[1;33m$1\033[0m"; }
red() { echo -e "\e[1;31m$1\033[0m"; }

[[ $EUID -ne 0 ]] && red "请在 root 用户下运行此卸载脚本！" && exit 1

echo "=========================================================================================="
yellow " 正在开始完全卸载 Xray-core、Sing-box、Argo 隧道、acme.sh 及定时守护..."
echo "=========================================================================================="

# 1. 按运行态 init 类型停止服务（systemd / OpenRC / 无 init 容器）
_uninit="$(detect_init)"
if [ "$_uninit" = "systemd" ]; then
    for svc in xray cloudflared naive; do
        if systemctl list-unit-files 2>/dev/null | grep -q "^${svc}.service"; then
            echo "正在停止并移除 ${svc} 服务..."
            systemctl stop "$svc" >/dev/null 2>&1
            systemctl disable "$svc" >/dev/null 2>&1
        fi
        rm -f "/etc/systemd/system/${svc}.service"
    done
    systemctl daemon-reload >/dev/null 2>&1
    systemctl reset-failed >/dev/null 2>&1
elif [ "$_uninit" = "openrc" ]; then
    for svc in xray cloudflared naive; do
        if [ -f "/etc/init.d/${svc}" ]; then
            echo "正在停止并移除 OpenRC 服务 ${svc}..."
            rc-service "$svc" stop >/dev/null 2>&1
            rc-update del "$svc" default >/dev/null 2>&1
            rm -f "/etc/init.d/${svc}"
        fi
    done
else
    echo "当前为无 init 环境（PID 1=$(cat /proc/1/comm 2>/dev/null || echo unknown)），直接停止进程并清理 pidfile..."
    for svc in xray cloudflared naive; do
        if [ -f "/run/${svc}.pid" ]; then
            kill "$(cat "/run/${svc}.pid" 2>/dev/null)" 2>/dev/null
            rm -f "/run/${svc}.pid"
        fi
    done
    rm -f /etc/systemd/system/xray.service /etc/systemd/system/cloudflared.service /etc/systemd/system/naive.service
    rm -f /etc/init.d/xray /etc/init.d/cloudflared /etc/init.d/naive
fi

# 2. 兼容清理 OpenRC 服务 (Alpine 等系统)
if command -v rc-service >/dev/null 2>&1; then
    for svc in xray cloudflared naive; do
        if [ -f "/etc/init.d/${svc}" ]; then
            echo "正在停止并移除 OpenRC 服务 ${svc}..."
            rc-service "$svc" stop >/dev/null 2>&1
            rc-update del "$svc" default >/dev/null 2>&1
            rm -f "/etc/init.d/${svc}"
        fi
    done
fi

# 3. 彻底结束残留进程（pkill 不可用时用 /proc 兜底）
_kill_pat() {
    local pat="$1" _d _pid _cmd
    if command -v pkill >/dev/null 2>&1; then
        pkill -9 -f "$pat" 2>/dev/null || true
        return 0
    fi
    for _d in /proc/[0-9]*; do
        _pid="${_d#/proc/}"
        _cmd="$(tr '\0' ' ' < "$_d/cmdline" 2>/dev/null)"
        case "$_cmd" in
            *"$pat"*) [ "$_pid" != "$$" ] && kill -9 "$_pid" 2>/dev/null ;;
        esac
    done
    return 0
}
_kill_pat "/etc/xray/xray"
_kill_pat "/etc/xray/cloudflared"
_kill_pat "/usr/local/singbox_naive/sing-box"
_kill_pat "cloudflared"

# 4. 清理程序文件、配置及证书目录
echo "正在清理安装目录、配置文件及证书残留..."
rm -rf /etc/xray
rm -rf /usr/local/singbox_naive
rm -rf /root/easyshare
rm -rf /tmp/sing-box* /tmp/xray*

# 5. 彻底卸载 acme.sh 及其定时任务与 Alpine crond 守护
if [ -f "$HOME/.acme.sh/acme.sh" ]; then
    echo "正在卸载 acme.sh 及其系统定时任务..."
    "$HOME/.acme.sh/acme.sh" --uninstall >/dev/null 2>&1
    rm -rf "$HOME/.acme.sh"
    
    # 清理 crontab 任务
    crontab -l 2>/dev/null | grep -v "acme.sh" | crontab - 2>/dev/null || true
    
    # 针对 Alpine 清理 crond 服务
    if command -v rc-service >/dev/null 2>&1 && [ -f /etc/init.d/crond ]; then
        rc-service crond stop >/dev/null 2>&1
        rc-update del crond default >/dev/null 2>&1
    fi
    green "acme.sh 已彻底卸载！"
else
    yellow "未检测到 acme.sh 安装路径，跳过..."
fi

echo "=========================================================================================="
# 清理无 init 环境遗留的启动器/日志
rm -rf /var/log/xray-go
green " 卸载完成！已清理服务单元/init 脚本、配置文件、Argo 隧道与 acme.sh。"
yellow "  说明：无 init 容器里不存在“开机自启”可禁用，进程已通过 pidfile/pkill 结束。"
echo "=========================================================================================="
