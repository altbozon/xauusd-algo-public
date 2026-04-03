#!/bin/bash
# run_backtest.sh — Run MT5 backtest or optimization for a given EA (VPS-native)
# Usage: ~/scripts/run_backtest.sh <ea_name> [symbol] [period] [from_date] [to_date] [mode]
#   ea_name   : filename without extension (e.g. v31, AskrCapital_USDJPY_v1)
#   symbol    : default XAUUSD
#   period    : numeric MT5 period — 1=M1 5=M5 15=M15 60=H1 (default 1)
#   from_date : YYYY.MM.DD  (default: 1 year ago)  — use "" to keep default
#   to_date   : YYYY.MM.DD  (default: today)        — use "" to keep default
#   mode      : "backtest" (default) or "optimize"
#
# Examples:
#   ~/scripts/run_backtest.sh v31
#   ~/scripts/run_backtest.sh AskrCapital_USDJPY_v1 USDJPY 60
#   ~/scripts/run_backtest.sh AskrCapital_USDJPY_v1 USDJPY 60 "" "" optimize
#   ~/scripts/run_backtest.sh AskrCapital_USDJPY_v1 USDJPY 60 2024.04.01 2026.04.01
#
# Optimize mode: requires backtest/sets/<ea_name>.set in the repo (~/xauusd-algo)
# Results: top 10 passes ranked by Profit Factor printed to stdout
#
# Run ON THE VPS. From Mac/OpenClaw:
#   ssh ubuntu@100.113.139.42 "~/scripts/run_backtest.sh v31"

set -euo pipefail

EA_NAME="${1:-}"
SYMBOL="${2:-XAUUSD}"
PERIOD="${3:-1}"
FROM_ARG="${4:-}"
TO_ARG="${5:-}"
MODE="${6:-backtest}"

if [[ -z "$EA_NAME" ]]; then
    echo "ERROR: EA name required (e.g. run_backtest.sh v31)" >&2
    exit 1
fi

# ── Paths ─────────────────────────────────────────────────────────────────────
MT5_DIR="/home/ubuntu/.wine/drive_c/Program Files/MetaTrader 5"
EXPERTS_DIR="$MT5_DIR/MQL5/Experts/Advisors"
TESTER_INI="$HOME/.wine/drive_c/windows/temp/tester.ini"
WINE_LOG="/tmp/mt5_tester.log"
LOGIN="${MT5_LOGIN:-YOUR_BROKER_LOGIN}"
SERVER="${MT5_SERVER:-YOUR_BROKER_SERVER}"
REPORT_NAME="BacktestReport_${EA_NAME}"

# ── Dates ────────────────────────────────────────────────────────────────────
TO_DATE="${TO_ARG:-$(date +%Y.%m.%d)}"
FROM_DATE="${FROM_ARG:-$(date -d "1 year ago" +%Y.%m.%d)}"

# ── Ensure EA exists ──────────────────────────────────────────────────────────
EA_MQ5="$EXPERTS_DIR/${EA_NAME}.mq5"
EA_EX5="$EXPERTS_DIR/${EA_NAME}.ex5"

if [[ ! -f "$EA_MQ5" ]]; then
    echo "ERROR: ${EA_NAME}.mq5 not found in Experts/Advisors" >&2
    echo "  Deploy it first: ~/scripts/deploy_ea.sh ${EA_NAME}" >&2
    exit 1
fi

# ── Compile if .ex5 missing or stale ─────────────────────────────────────────
if [[ ! -f "$EA_EX5" ]] || [[ "$EA_MQ5" -nt "$EA_EX5" ]]; then
    echo ">>> Compiling ${EA_NAME}.mq5 (MetaEditor + xdotool F7)..."
    DISPLAY=:99 WINEPREFIX=/home/ubuntu/.wine wine \
        "$MT5_DIR/MetaEditor64.exe" /portable \
        "C:\\Program Files\\MetaTrader 5\\MQL5\\Experts\\Advisors\\${EA_NAME}.mq5" \
        > /tmp/metaeditor_compile.log 2>&1 &
    ME_PID=$!
    sleep 20
    WIN=$(DISPLAY=:99 xdotool search --name "MetaEditor" 2>/dev/null | head -1)
    if [[ -n "$WIN" ]]; then
        DISPLAY=:99 xdotool windowactivate --sync "$WIN" 2>/dev/null || true
        sleep 1
        DISPLAY=:99 xdotool key --window "$WIN" F7 2>/dev/null || true
        echo "    F7 sent — waiting for compile..."
        sleep 8
    else
        echo "    WARNING: MetaEditor window not found — compile may have failed" >&2
    fi
    kill "$ME_PID" 2>/dev/null || true
    sleep 2

    if [[ ! -f "$EA_EX5" ]]; then
        echo "ERROR: compile failed — ${EA_NAME}.ex5 not created" >&2
        exit 1
    fi
    echo "    Compiled OK: $(ls -lh "$EA_EX5" | awk '{print $5, $6, $7, $8}')"
else
    echo ">>> ${EA_NAME}.ex5 up to date — skipping compile"
fi

# ── Deploy .set file (optimize mode only) ────────────────────────────────────
if [[ "$MODE" == "optimize" ]]; then
    SET_SRC="$HOME/xauusd-algo/backtest/sets/${EA_NAME}.set"
    SET_DST="$MT5_DIR/MQL5/Profiles/Tester/${EA_NAME}.set"
    if [[ ! -f "$SET_SRC" ]]; then
        echo "ERROR: .set file not found: $SET_SRC" >&2
        echo "  Create: xauusd-algo/backtest/sets/${EA_NAME}.set" >&2
        exit 1
    fi
    echo ">>> Deploying .set file as UTF-16-LE: $SET_DST"
    python3 - "$SET_SRC" "$SET_DST" << 'PYEOF'
import sys
src, dst = sys.argv[1], sys.argv[2]
with open(src, 'r', encoding='utf-8') as f:
    lines = [l.rstrip('\n') for l in f if l.strip() and not l.strip().startswith(';')]
with open(dst, 'wb') as f:
    f.write(b'\xff\xfe')  # UTF-16-LE BOM
    for line in lines:
        f.write((line + '\r\n').encode('utf-16-le'))
print(f"    Written {len(lines)} params to {dst}")
PYEOF
fi

# ── Cleanup on exit: always restart live MT5 ─────────────────────────────────
cleanup() {
    echo ">>> Restarting live MT5..."
    sudo systemctl start mt5-live
}
trap cleanup EXIT

# ── Stop live MT5 (kill process directly — systemctl alone orphans terminal64) ─
echo ">>> Stopping live MT5..."
sudo systemctl stop mt5-live 2>/dev/null || true
sleep 1
pkill -f 'terminal64.exe.*live' 2>/dev/null || true
sleep 2

# ── Write tester.ini ─────────────────────────────────────────────────────────
echo ">>> Writing tester.ini [${MODE}]: ${EA_NAME} | ${SYMBOL} | Period=${PERIOD} | ${FROM_DATE}→${TO_DATE}"
{
    printf '[Common]\r\nLogin=%s\r\nServer=%s\r\n\r\n' "$LOGIN" "$SERVER"
    printf '[Tester]\r\nExpert=Advisors\\%s.ex5\r\nSymbol=%s\r\nPeriod=%s\r\nModel=4\r\n' "$EA_NAME" "$SYMBOL" "$PERIOD"
    printf 'FromDate=%s\r\nToDate=%s\r\n' "$FROM_DATE" "$TO_DATE"
    printf 'Deposit=10000\r\nCurrency=USD\r\nLeverage=1:100\r\nVisual=0\r\n'
    printf 'Report=%s\r\nReplaceReport=1\r\nShutdownTerminal=1\r\n' "$REPORT_NAME"
    if [[ "$MODE" == "optimize" ]]; then
        printf 'Optimization=2\r\nOptimizationCriterion=2\r\n'
    fi
} > "$TESTER_INI"

# Append [TesterInputs] inline — avoids ExpertParameters path resolution bugs
# In optimize mode: only lines with || (ranges). In backtest mode: all lines (fixed overrides).
SET_FOR_INI="$HOME/xauusd-algo/backtest/sets/${EA_NAME}.set"
if [[ "$MODE" == "optimize" ]] || [[ -f "$SET_FOR_INI" ]]; then
    _INJECT_SRC="${SET_SRC:-$SET_FOR_INI}"
    if [[ -f "$_INJECT_SRC" ]]; then
        echo ">>> Embedding [TesterInputs] into tester.ini from $(basename $_INJECT_SRC)..."
        python3 - "$_INJECT_SRC" "$TESTER_INI" "$MODE" << 'PYEOF'
import sys
set_file, ini_file, mode = sys.argv[1], sys.argv[2], sys.argv[3]
with open(set_file, 'r', encoding='utf-8') as f:
    raw = [l.rstrip('\n') for l in f if l.strip() and not l.strip().startswith(';')]
lines = []
for l in raw:
    if '||' in l:
        # Optimization range line — fix Y/N -> true/false
        l = l.replace('||Y', '||true').replace('||N', '||false')
        l = l.replace('||y', '||true').replace('||n', '||false')
        if mode == 'backtest':
            # In backtest mode strip the range — keep only the default value
            l = l.split('||')[0]
        lines.append(l)
    else:
        # Plain param=value — always include (skip InpComment string params)
        if '=' in l:
            lines.append(l)
with open(ini_file, 'a') as f:
    f.write('\r\n[TesterInputs]\r\n')
    for line in lines:
        f.write(line + '\r\n')
print(f"    {len(lines)} params written to [TesterInputs]")
PYEOF
    fi
fi

# ── Start MT5 ────────────────────────────────────────────────────────────────
echo ">>> Starting MT5 (${MODE})..."
DISPLAY=:99 WINEPREFIX=/home/ubuntu/.wine \
    wine "$MT5_DIR/terminal64.exe" /portable \
    "/config:C:\\windows\\temp\\tester.ini" \
    > "$WINE_LOG" 2>&1 &
MT5_PID=$!
echo ">>> MT5 PID=$MT5_PID"

# ── Wait with timeout ────────────────────────────────────────────────────────
TIMEOUT=1800          # 30 min for single backtest
[[ "$MODE" == "optimize" ]] && TIMEOUT=10800  # 3 hours for optimization
ELAPSED=0
while kill -0 "$MT5_PID" 2>/dev/null; do
    sleep 15
    ELAPSED=$((ELAPSED + 15))
    echo "    Running... ${ELAPSED}s"
    if [[ $ELAPSED -ge $TIMEOUT ]]; then
        echo "ERROR: timed out after ${TIMEOUT}s" >&2
        kill "$MT5_PID" 2>/dev/null || true
        exit 1
    fi
done
echo ">>> MT5 exited after ${ELAPSED}s"

# ── Parse report ──────────────────────────────────────────────────────────────
# MT5 saves report to MT5 root dir (not a Tester/ subfolder)
REPORT=""
for candidate in \
    "$MT5_DIR/${REPORT_NAME}.htm" \
    "$MT5_DIR/${REPORT_NAME}.html" \
    "$MT5_DIR/BacktestReport.htm" \
    "$MT5_DIR/BacktestReport.html"; do
    if [[ -f "$candidate" ]]; then
        REPORT="$candidate"
        break
    fi
done

echo ""
echo "=== RESULT [${MODE}]: ${EA_NAME} | ${SYMBOL} | Period=${PERIOD} | ${FROM_DATE}→${TO_DATE} ==="
if [[ -z "$REPORT" ]]; then
    echo "  Report not found — check $WINE_LOG"
elif [[ "$MODE" == "optimize" ]]; then
    python3 - "$REPORT" << 'PY'
import sys, re

with open(sys.argv[1], encoding="utf-16-le", errors="replace") as f:
    html = f.read()

def strip_tags(s):
    return re.sub(r'<[^>]+>', '', s).strip()

# MT5 optimization HTML uses <th> for headers, <td> for data rows
rows = re.findall(r'<tr[^>]*>(.*?)</tr>', html, re.DOTALL | re.IGNORECASE)

headers = []
parsed = []
for row in rows:
    # Try <th> first (header row), then <td> (data rows)
    th_cells = [strip_tags(c) for c in re.findall(r'<th[^>]*>(.*?)</th>', row, re.DOTALL | re.IGNORECASE)]
    td_cells = [strip_tags(c) for c in re.findall(r'<td[^>]*>(.*?)</td>', row, re.DOTALL | re.IGNORECASE)]
    if th_cells and not headers:
        headers = th_cells
    elif td_cells and len(td_cells) >= 3:
        parsed.append(td_cells)

# Fallback: if no <th> found, first <td> row that looks like headers
if not headers:
    for row in rows:
        cells = [strip_tags(c) for c in re.findall(r'<td[^>]*>(.*?)</td>', row, re.DOTALL | re.IGNORECASE)]
        if cells and cells[0].strip().lower() in ('pass', '#', 'no.', 'no'):
            headers = cells
            break

if not headers or not parsed:
    print("  Could not parse optimization table")
    print("  Report:", sys.argv[1])
    # Dump first 2000 chars for diagnosis
    print("  HTML preview:", html[:2000])
    sys.exit(0)

def safe_float(s):
    try: return float(s.replace(',', '').replace('%', '').replace(' ', ''))
    except: return 0.0

# Find Profit Factor column (clamp to valid range)
pf_idx = min(1, len(headers) - 1)
for i, h in enumerate(headers):
    if 'profit factor' in h.lower() or h.lower() == 'result':
        pf_idx = i
        break

parsed.sort(key=lambda r: safe_float(r[pf_idx]) if len(r) > pf_idx else 0.0, reverse=True)

show_cols = min(8, len(headers))
print(f"  Total passes : {len(parsed)}")
print(f"  Sorted by    : col {pf_idx} = '{headers[pf_idx] if pf_idx < len(headers) else '?'}'")
print()
print("  " + "  ".join(f"{headers[i]:<14}" for i in range(show_cols)))
print("  " + "-" * (show_cols * 16))
for row in parsed[:10]:
    print("  " + "  ".join(f"{(row[i] if i < len(row) else ''):<14}" for i in range(show_cols)))
print()
print("  Report:", sys.argv[1])
PY
else
    python3 - "$REPORT" << 'PY'
import sys, re

with open(sys.argv[1], encoding="utf-16-le", errors="replace") as f:
    html = f.read()

# MT5 HTML: <td ...>Label:</td><td [colspan="2"]><b>VALUE</b></td>
def val(label):
    m = re.search(re.escape(label) + r':</td>\s*<td[^>]*><b>(.*?)</b>', html, re.IGNORECASE)
    return m.group(1).strip() if m else "n/a"

print("  Total trades :", val("Total Trades"))
print("  Net profit   :", val("Total Net Profit"))
print("  Profit factor:", val("Profit Factor"))
print("  Max DD (bal) :", val("Balance Drawdown Relative"))
print("  Max DD (eq)  :", val("Equity Drawdown Relative"))
print("  Win rate     :", val("Profit Trades (% of total)"))
print("  Longs (won%) :", val("Long Trades (won %)"))
print("  Shorts(won%) :", val("Short Trades (won %)"))
print("  Sharpe ratio :", val("Sharpe Ratio"))
print("  Report       :", sys.argv[1])
PY
fi
echo "======================================="
