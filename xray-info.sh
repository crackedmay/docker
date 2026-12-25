#!/bin/bash

export LANG=en_US.UTF-8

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
red() { echo -e "\e[1;91m$1\033[0m"; }

work_dir="/etc/xray"
config_file="${work_dir}/config.json"
url_file="${work_dir}/url.txt"

# 1. 检查 Xray 是否安装及配置文件是否存在
if [ ! -f "$config_file" ]; then
    red "错误：未检测到 Xray 配置文件，请确认是否已部署！"
    exit 1
fi

green "=========================================================================================="
green " Xray 节点运行状态与链接一键查询工具"
green "=========================================================================================="

# 2. 检查核心服务运行状态（多后端：systemd / OpenRC / 无 init 容器）
_svc_running() {
    local name="$1" pat="$2" _pid
    case "$(detect_init)" in
        systemd) systemctl is-active --quiet "$name" 2>/dev/null; return $? ;;
        openrc)  rc-service "$name" status >/dev/null 2>&1; return $? ;;
        none)
            if [ -f "/run/${name}.pid" ]; then
                _pid="$(cat "/run/${name}.pid" 2>/dev/null)"
                [ -n "$_pid" ] && kill -0 "$_pid" 2>/dev/null && return 0
            fi
            if command -v pgrep >/dev/null 2>&1; then
                pgrep -f "$pat" >/dev/null 2>&1 && return 0
            else
                for _d in /proc/[0-9]*; do
                    case "$(tr '\0' ' ' < "$_d/cmdline" 2>/dev/null)" in
                        *"$pat"*) return 0 ;;
                    esac
                done
            fi
            return 1
            ;;
    esac
}
_init_kind="$(detect_init)"
if _svc_running xray "/etc/xray/xray run"; then
    green " [√] Xray 服务状态: 正在运行 (Running, init=${_init_kind})"
else
    if [ "$_init_kind" = "none" ]; then
        yellow " [?] Xray 服务状态: 未检测到运行进程（无 init 环境，无法进一步确认）"
    else
        red " [×] Xray 服务状态: 未运行或已停止"
    fi
fi

if [ -f /etc/systemd/system/cloudflared.service ] || [ -f /etc/init.d/cloudflared ] || [ -f /run/cloudflared.pid ] || [ -f /etc/xray/start-cloudflared.sh ]; then
    if _svc_running cloudflared "/etc/xray/cloudflared tunnel"; then
        green " [√] Cloudflared Argo 隧道状态: 正在运行 (Running, init=${_init_kind})"
    else
        yellow " [-] Cloudflared Argo 隧道状态: 已安装但未运行"
    fi
fi

echo "------------------------------------------------------------------------------------------"

# 3. 检查本地是否直接存有历史 url.txt，有则直接输出，无则提示
if [ -f "$url_file" ] && [ -s "$url_file" ]; then
    green "【本地保存的节点明细链接】："
    cat "$url_file"
    echo "------------------------------------------------------------------------------------------"
    
    # 重新生成并打印 Base64 编码
    base64_str=$(cat "$url_file" | base64 | tr -d '\n' | tr -d '\r')
    green "【Base64 订阅链接】："
    yellow "$base64_str"
else
    yellow "提示：未找到历史 url.txt 缓存文件，请重新运行部署脚本或检查 /etc/xray 目录。"
fi

green "=========================================================================================="
