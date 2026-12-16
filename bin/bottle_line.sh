#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
FIX_SIG_SCRIPT="$SCRIPT_DIR/bottle_fix-line-sig.sh"
BOTTLES_CLI=(flatpak run --command=bottles-cli com.usebottles.bottles)

stop_bottle() {
    "${BOTTLES_CLI[@]}" stop -b LINE
}

usage() {
    printf '用法：%s [--run|--stop|-h|--help]\n' "${0##*/}"
    printf '\n'
    printf '  --run       （預設）啟動 LINE Bottle。\n'
    printf '  --stop      停止 LINE Bottle。\n'
    printf '  -h, --help  顯示此說明訊息。\n'
    printf '\n'
}

if (($# > 0)); then
    case "$1" in
        --run)
            (($# == 1)) || { usage >&2; exit 2; }
            ;;
        --stop)
            (($# == 1)) || { usage >&2; exit 2; }
            stop_bottle
            exit
            ;;
        -h|--help)
            (($# == 1)) || { usage >&2; exit 2; }
            usage
            exit 0
            ;;
        *)
            usage >&2
            exit 2
            ;;
    esac
fi

if [ ! -x "$FIX_SIG_SCRIPT" ]; then
    echo "找不到或無法執行簽章修復腳本：$FIX_SIG_SCRIPT" >&2
    exit 1
fi

"$FIX_SIG_SCRIPT"

exec "${BOTTLES_CLI[@]}" run -b LINE -p LineLauncher
