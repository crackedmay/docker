#!/bin/bash
# Xray-go 容器兼容部署引导脚本
# 用法：
#   bash deploy.sh                          # 自动选择 init 类型并部署（参数同原脚本）
#   bash deploy.sh xhttp-h3 xhttp-domain=xx xhttp-api=xx
#   bash deploy.sh check                    # 只检查环境，不做修改
#   bash deploy.sh start|stop|status        # 手动控制已部署的服务
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MAIN="$SCRIPT_DIR/xray-go.sh"
LOG_DIR="/var/log/xray-go"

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

cmd="${1:-deploy}"

case "$cmd" in
    check)
        bash "$MAIN" check
        exit $?
        ;;
    start|stop|status)
        kind="$(detect_init)"
        svc="${2:-all}"
        [ "$svc" = "all" ] && svcs="xray cloudflared naive" || svcs="$svc"
        for s in $svcs; do
            launcher="/etc/xray/start-${s}.sh"
            [ "$s" = naive ] && launcher="/usr/local/singbox_naive/start-naive.sh"
            case "$cmd" in
                start)
                    case "$kind" in
                        systemd) systemctl start "$s" ;;
                        openrc)  rc-service "$s" start ;;
                        none)
                            [ -x "$launcher" ] || { echo "缺少 $launcher（未部署？）"; continue; }
                            mkdir -p "$LOG_DIR"
                            setsid nohup "$launcher" >>"$LOG_DIR/${s}.log" 2>&1 </dev/null &
                            echo $! > "/run/${s}.pid"
                            echo "已启动 $s (pid $(cat /run/${s}.pid))"
                            ;;
                    esac
                    ;;
                stop)
                    case "$kind" in
                        systemd) systemctl stop "$s" ;;
                        openrc)  rc-service "$s" stop ;;
                        none)
                            [ -f "/run/${s}.pid" ] && kill "$(cat /run/${s}.pid 2>/dev/null)" 2>/dev/null
                            rm -f "/run/${s}.pid"
                            echo "已停止 $s"
                            ;;
                    esac
                    ;;
                status)
                    case "$kind" in
                        systemd) systemctl is-active "$s" ;;
                        openrc)  rc-service "$s" status ;;
                        none)
                            if [ -f "/run/${s}.pid" ] && kill -0 "$(cat /run/${s}.pid 2>/dev/null)" 2>/dev/null; then
                                echo "$s: running (pid $(cat /run/${s}.pid))"
                            else
                                echo "$s: stopped/unknown"
                            fi
                            ;;
                    esac
                    ;;
            esac
        done
        exit 0
        ;;
esac

if [ ! -f "$MAIN" ]; then
    echo "找不到 $MAIN"
    exit 1
fi

bash "$MAIN" "$@"
rc=$?
if [ $rc -ne 0 ]; then
    echo "部署脚本返回 $rc（有服务未确认启动成功），请查看 $LOG_DIR/*.log"
    exit $rc
fi
exit 0
