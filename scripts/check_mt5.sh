#!/bin/bash
# check_mt5.sh — MT5 health check for OpenClaw / manual use
# Usage: ./check_mt5.sh [lines]
#   lines = number of journal lines to show (default: 20)
#
# What it checks:
#   1. systemd service status (mt5-live)
#   2. Whether the Wine/MT5 process is actually running
#   3. Last N lines of today's MT5 journal (UTF-16-LE decoded)
#   4. Memory and CPU usage of the MT5 process

LINES=${1:-20}
JOURNAL_DIR="/home/ubuntu/.wine/drive_c/Program Files/MetaTrader 5/logs"
TODAY=$(date +%Y%m%d)
JOURNAL="$JOURNAL_DIR/$TODAY.log"

echo "=============================="
echo " MT5 Health Check — $(date '+%Y-%m-%d %H:%M:%S')"
echo "=============================="

# 1. systemd service status
echo ""
echo "--- systemd (mt5-live) ---"
systemctl is-active mt5-live &>/dev/null && echo "Service: ACTIVE" || echo "Service: INACTIVE"

# 2. Process check
echo ""
echo "--- Process ---"
MT5_PID=$(pgrep -f "terminal64.exe" 2>/dev/null | head -1)
if [ -n "$MT5_PID" ]; then
    echo "MT5 process: RUNNING (PID $MT5_PID)"

    # CPU and memory usage
    PS_OUT=$(ps -p "$MT5_PID" -o pid,pcpu,pmem,rss,etime --no-headers 2>/dev/null)
    if [ -n "$PS_OUT" ]; then
        echo "PID    %CPU  %MEM    RSS      ELAPSED"
        echo "$PS_OUT"
    fi
else
    echo "MT5 process: NOT FOUND"
fi

# 3. Journal — last N lines (MT5 logs are UTF-16-LE)
echo ""
echo "--- MT5 Journal (last $LINES lines) ---"
if [ -f "$JOURNAL" ]; then
    python3 -c "
import sys
path = sys.argv[1]
n = int(sys.argv[2])
data = open(path, 'rb').read()
if data[:2] in (b'\xff\xfe', b'\xfe\xff'):
    text = data[2:].decode('utf-16-le', errors='replace')
else:
    text = data.decode('utf-8', errors='replace')
lines = [l for l in text.splitlines() if l.strip()]
print('\n'.join(lines[-n:]))
" "$JOURNAL" "$LINES"
else
    echo "No journal found for today ($TODAY)"
    # Try most recent journal
    LATEST=$(ls -t "$JOURNAL_DIR"/*.log 2>/dev/null | head -1)
    if [ -n "$LATEST" ]; then
        echo "(Showing latest available: $(basename $LATEST))"
        python3 -c "
import sys
path = sys.argv[1]
n = int(sys.argv[2])
data = open(path, 'rb').read()
if data[:2] in (b'\xff\xfe', b'\xfe\xff'):
    text = data[2:].decode('utf-16-le', errors='replace')
else:
    text = data.decode('utf-8', errors='replace')
lines = [l for l in text.splitlines() if l.strip()]
print('\n'.join(lines[-n:]))
" "$LATEST" "$LINES"
    fi
fi

# 4. System resources
echo ""
echo "--- System Resources ---"
free -h | awk '/^Mem:/ {printf "RAM: %s used / %s total\n", $3, $2}'
echo "Load: $(uptime | awk -F'load average:' '{print $2}' | xargs)"

echo ""
echo "=============================="
