#!/bin/bash
# A stale PYTHONHOME/PYTHONPATH from an older Python breaks every interpreter
# ("platform independent libraries <prefix>"). GGeo is self-contained; ignore.
unset PYTHONHOME PYTHONPATH 2>/dev/null
clear
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Interpreter resolution: prefer an explicitly supported Python (3.11-3.13)
# instead of whatever `python3` happens to be (could be older/newer).
PY=""
for c in python3.13 python3.12 python3.11 python3; do
    if command -v "$c" >/dev/null 2>&1; then
        v=$("$c" -c 'import sys;print(f"{sys.version_info.major}.{sys.version_info.minor}")' 2>/dev/null || echo "0")
        case "$v" in
            3.11|3.12|3.13) PY="$c"; break ;;
        esac
    fi
done

if [ -z "$PY" ]; then
    echo "GGeo requires Python 3.11, 3.12, or 3.13."
    echo "Run Install-GGEO.command, or install Python from https://www.python.org/downloads/"
    read -n 1 -s -r -p "Press any key to exit..."
    exit 1
fi

"$PY" _internal/scripts/menu.py
rc=$?

if [ "$TERM_PROGRAM" = "Apple_Terminal" ]; then
    tty_path=$(tty)
    osascript >/dev/null 2>&1 <<APPLE
tell application "Terminal"
    repeat with w in windows
        try
            if (tty of selected tab of w as text) is equal to "$tty_path" then
                close w saving no
                exit repeat
            end if
        end try
    end repeat
end tell
APPLE
fi
exit $rc
