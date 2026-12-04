#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
#
# 统一的应用试跑入口：先增量编译到最新，再用刚生成的 build/bin/mine 启动。
#
# 用法:
#   scripts/run-app.sh wecom            # 企业微信 dmg
#   scripts/run-app.sh wechat           # 微信 dmg
#   scripts/run-app.sh <path-to.dmg|.app> [秒数]
#
# 环境变量:
#   SECONDS_TO_RUN  运行时长（默认 45）
#   NO_BUILD=1      跳过编译，直接用现有二进制
#   STUB=0          关闭 MINE_STUB_MISSING（默认开启，便于越过未实现的可选符号）
#   VERBOSE=1       加 --verbose 输出加载器事件
#   TRACE_EXC=1     打印未捕获异常原因
#   LOGDIR          日志目录（默认 /tmp/mine-logs）
#
# 输出:
#   $LOGDIR/<name>.log   本次运行完整日志
#   结束时打印窗口列表、错误行与日志尾部

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 1

TARGET="${1:-}"
DURATION="${2:-${SECONDS_TO_RUN:-45}}"
LOGDIR="${LOGDIR:-/tmp/mine-logs}"
MINE="$ROOT/build/bin/mine"

if [[ -z "$TARGET" ]]; then
    sed -n '3,26p' "$0" | sed 's/^# \{0,1\}//'
    exit 2
fi

case "$TARGET" in
    wecom|wxwork) APP="$ROOT/macos-apps/WeCom_5.0.13.91309_Intel.dmg"; NAME=wecom ;;
    wechat)       APP="$ROOT/macos-apps/WeChatMac_4.2.1.dmg";          NAME=wechat ;;
    # TODO: 添加更多应用
    *)            APP="$TARGET"; NAME="$(basename "${TARGET%.*}")" ;;
esac

if [[ ! -e "$APP" ]]; then
    echo "找不到应用: $APP" >&2
    exit 1
fi

mkdir -p "$LOGDIR"
LOG="$LOGDIR/$NAME.log"

# ---- 1. 编译到最新 -------------------------------------------------------
if [[ "${NO_BUILD:-0}" != "1" ]]; then
    echo "[build] ninja -C build mine mine_guest"
    if ! ninja -C build mine mine_guest >"$LOGDIR/.build.log" 2>&1; then
        echo "[build] 失败，最后 30 行:" >&2
        tail -30 "$LOGDIR/.build.log" >&2
        exit 1
    fi
    echo "[build] ok  ($(date -r "$MINE" '+%H:%M:%S'))"
fi

# ---- 2. 组装环境 ---------------------------------------------------------
export DISPLAY="${DISPLAY:-:0}"
ENVS=()
[[ "${STUB:-1}" != "0" ]]        && ENVS+=("MINE_STUB_MISSING=1")
[[ "${TRACE_EXC:-0}" == "1" ]]   && ENVS+=("MINE_TRACE_EXCEPTIONS=1")
[[ "${VERBOSE:-0}" == "1" ]]     && ENVS+=("MINE_TRACE_IMAGES=1")

ARGS=(run)
[[ "${VERBOSE:-0}" == "1" ]] && ARGS+=(--verbose)
ARGS+=("$APP")

# ---- 3. 启动 -------------------------------------------------------------
pkill -f "bin/mine run" 2>/dev/null
sleep 1

echo "[run] $MINE ${ARGS[*]}  (${DURATION}s)"
START=$(date +%s)
( env "${ENVS[@]}" timeout "$DURATION" "$MINE" "${ARGS[@]}" >"$LOG" 2>&1 ; echo $? >"$LOGDIR/.exit" ) &
PID=$!

# 运行中间截图检查点
CHECK=$(( DURATION > 20 ? 20 : DURATION ))
sleep "$CHECK"
echo "=== [$(( $(date +%s) - START ))s] windows ==="
xwininfo -root -tree 2>/dev/null | grep -iE "wecom|企业微信|wechat|微信|微信|Loading" | head -10

wait $PID 2>/dev/null
CODE="$(cat "$LOGDIR/.exit" 2>/dev/null)"
END=$(date +%s)

echo "=== exit=$CODE  elapsed=$((END-START))s  log=$LOG ==="
echo "=== windows ==="
xwininfo -root -tree 2>/dev/null | grep -iE "wecom|企业微信|wechat|微信|Loading" | head -10
echo "=== errors ==="
grep -aE '"error"|mine: raise|mine: uncaught|abort_reason|SIGSEGV|SIGABRT' "$LOG" | tail -5 | cut -c1-240
echo "=== stubbed symbols ==="
grep -ac "stubbing missing" "$LOG" 2>/dev/null
echo "=== tail ==="
tail -5 "$LOG" | cut -c1-200
