#!/bin/bash
# run_optimize_loop.sh — Generic brute-force optimizer for MT5 EAs under Wine/Hangover
#
# Usage: ~/scripts/run_optimize_loop.sh <ea_name> [symbol] [period] [from] [to] [--workers=N]
#
# Config: ~/scripts/optgrid_<ea_name>.cfg
#   SWEEP <param> <val1> <val2> ...   — varied params (all combos tried)
#   FIXED <param> <value>             — constant params (same every pass)
#
# Examples:
#   ~/scripts/run_optimize_loop.sh AMD_AUDUSD_v1 AUDUSD 60 2025.04.01 2026.04.01
#   ~/scripts/run_optimize_loop.sh AMD_AUDUSD_v1 AUDUSD 60 2025.04.01 2026.04.01 --workers=4
#
# Results: /tmp/optloop_<ea>_<date>.csv  (sorted by PF, top 10 printed)
# Parallel: workers use ~/.wine-mt5-1 ... ~/.wine-mt5-N  (run setup_parallel_prefixes.sh first)

set -euo pipefail

# ── Parse --workers=N, --model=N, --start-slot=K from args ──────────────────
WORKERS=1
MODEL=4
START_SLOT=0   # 0 = legacy sequential (uses primary .wine); 1+ = dispatcher mode
RESUME=0       # 1 = skip already-completed passes (read count from existing CSV)
POSITIONAL=()
for arg in "$@"; do
    if [[ "$arg" =~ ^--workers=([0-9]+)$ ]]; then
        WORKERS="${BASH_REMATCH[1]}"
    elif [[ "$arg" =~ ^--model=([0-9]+)$ ]]; then
        MODEL="${BASH_REMATCH[1]}"
    elif [[ "$arg" =~ ^--start-slot=([0-9]+)$ ]]; then
        START_SLOT="${BASH_REMATCH[1]}"
    elif [[ "$arg" == "--resume" ]]; then
        RESUME=1
    else
        POSITIONAL+=("$arg")
    fi
done
set -- "${POSITIONAL[@]:-}"

EA_NAME="${1:-}"
SYMBOL="${2:-XAUUSD}"
PERIOD="${3:-1}"
FROM_ARG="${4:-}"
TO_ARG="${5:-}"

if [[ -z "$EA_NAME" ]]; then
    echo "ERROR: EA name required" >&2; exit 1
fi

CFG_FILE="$HOME/scripts/optgrid_${EA_NAME}.cfg"
if [[ ! -f "$CFG_FILE" ]]; then
    echo "ERROR: Config not found: $CFG_FILE" >&2
    echo "       Create ~/scripts/optgrid_${EA_NAME}.cfg with SWEEP/FIXED directives" >&2
    exit 1
fi

PRIMARY_WINE="$HOME/.wine"
PRIMARY_MT5="$PRIMARY_WINE/drive_c/Program Files/MetaTrader 5"
EXPERTS_DIR="$PRIMARY_MT5/MQL5/Experts/Advisors"
LOGIN="${MT5_LOGIN:-YOUR_BROKER_LOGIN}"
SERVER="${MT5_SERVER:-YOUR_BROKER_SERVER}"
TO_DATE="${TO_ARG:-$(date +%Y.%m.%d)}"
FROM_DATE="${FROM_ARG:-$(date -d '1 year ago' +%Y.%m.%d)}"
RESULTS_CSV="/tmp/optloop_${EA_NAME}_$(date +%Y%m%d_%H%M).csv"
COMBOS_FILE="/tmp/optgrid_combos_${EA_NAME}.txt"
PARSE_PY="/tmp/parse_optreport_${EA_NAME}.py"

# ── Write report parser to temp file ─────────────────────────────────────────
cat > "$PARSE_PY" << 'PY'
import sys, re
report, pass_n, swept_vals = sys.argv[1], sys.argv[2], sys.argv[3]
try:
    with open(report, encoding="utf-16-le", errors="replace") as f:
        html = f.read()
except Exception:
    print(f"{pass_n},{swept_vals},ERR,ERR,ERR,ERR,ERR,ERR")
    sys.exit(0)
def val(label):
    m = re.search(re.escape(label) + r':</td>\s*<td[^>]*><b>(.*?)</b>', html, re.IGNORECASE)
    return m.group(1).strip() if m else ""
trades  = val("Total Trades")
profit  = val("Total Net Profit").replace("\u00a0", "").replace(",", "")
pf      = val("Profit Factor")
dd      = val("Balance Drawdown Relative")
wr_raw  = val("Profit Trades (% of total)")
wr      = wr_raw.split("(")[1].rstrip(")") if "(" in wr_raw else wr_raw
longs   = val("Long Trades (won %)")
print(f"{pass_n},{swept_vals},{trades},{profit},{pf},{dd},{wr},{longs}")
PY

# ── Generate combos via Python ────────────────────────────────────────────────
python3 - "$CFG_FILE" > "$COMBOS_FILE" << 'PY'
import sys, itertools
cfg = sys.argv[1]
sweep = []  # [(key, [values]), ...]
fixed = []  # [(key, value), ...]
with open(cfg) as f:
    for line in f:
        line = line.strip()
        if not line or line.startswith('#'): continue
        parts = line.split()
        if parts[0] == 'SWEEP':
            sweep.append((parts[1], parts[2:]))
        elif parts[0] == 'FIXED':
            fixed.append((parts[1], parts[2]))

swept_keys = [k for k, _ in sweep]
print("HEADER:" + ",".join(swept_keys))
for vals in itertools.product(*[v for _, v in sweep]):
    combo = "|".join(f"{k}={v}" for k, v in zip(swept_keys, vals))
    for k, v in fixed:
        combo += f"|{k}={v}"
    print("COMBO:" + combo)
PY

TOTAL=$(grep -c '^COMBO:' "$COMBOS_FILE" || echo 0)
CSV_SWEPT_HEADER=$(head -1 "$COMBOS_FILE" | cut -d: -f2)
SWEPT_N=$(echo "$CSV_SWEPT_HEADER" | tr ',' '\n' | wc -l)
PF_COL=$(( SWEPT_N + 4 ))   # Pass(1) + swept(N) + Trades(1) + NetProfit(1) + PF(1)

echo ">>> EA: $EA_NAME"
echo ">>> Config: $CFG_FILE"
echo ">>> Grid: $TOTAL combos  |  Workers: $WORKERS  |  Model: $MODEL"
echo ">>> Symbol: $SYMBOL  Period: $PERIOD  |  $FROM_DATE → $TO_DATE"
echo ""

# ── Compile .mq5 → .ex5 if needed (primary prefix only) ──────────────────────
EA_EX5="$EXPERTS_DIR/${EA_NAME}.ex5"
EA_MQ5="$EXPERTS_DIR/${EA_NAME}.mq5"
if [[ ! -f "$EA_EX5" ]] || { [[ -f "$EA_MQ5" ]] && [[ "$EA_MQ5" -nt "$EA_EX5" ]]; }; then
    echo ">>> Compiling ${EA_NAME}..."
    DISPLAY=:99 WINEPREFIX="$PRIMARY_WINE" wine \
        "$PRIMARY_MT5/MetaEditor64.exe" /portable \
        "C:\\Program Files\\MetaTrader 5\\MQL5\\Experts\\Advisors\\${EA_NAME}.mq5" \
        > /tmp/metaeditor_compile.log 2>&1 &
    ME_PID=$!
    sleep 20
    WIN=$(DISPLAY=:99 xdotool search --name "MetaEditor" 2>/dev/null | head -1) || true
    if [[ -n "$WIN" ]]; then
        DISPLAY=:99 xdotool windowactivate --sync "$WIN" 2>/dev/null || true
        sleep 1
        DISPLAY=:99 xdotool key --window "$WIN" F7 2>/dev/null || true
        sleep 8
    fi
    kill "$ME_PID" 2>/dev/null || true
    [[ -f "$EA_EX5" ]] || { echo "ERROR: compile failed — check /tmp/metaeditor_compile.log" >&2; exit 1; }
    echo ">>> Compiled: $(du -sh "$EA_EX5" | cut -f1)  $EA_EX5"
fi

# ── Sync .ex5 to all worker prefixes (parallel / dispatcher mode) ────────────
if [[ $WORKERS -gt 1 ]] || [[ $START_SLOT -gt 0 ]]; then
    for i in $(seq 1 $WORKERS); do
        slot=$(( START_SLOT > 0 ? START_SLOT + i - 1 : i ))
        prefix="$HOME/.wine-mt5-${slot}"
        if [[ ! -d "$prefix" ]]; then
            echo "ERROR: Worker prefix $prefix not found." >&2
            echo "       Run: bash ~/scripts/setup_parallel_prefixes.sh" >&2
            exit 1
        fi
        dst="$prefix/drive_c/Program Files/MetaTrader 5/MQL5/Experts/Advisors/"
        cp "$EA_EX5" "$dst"
    done
    echo ">>> .ex5 synced to $WORKERS worker prefix(es) starting at slot ${START_SLOT:-1}"
fi

# ── Stop live MT5 in sequential mode only (dispatcher always uses start-slot) ──
if [[ $WORKERS -eq 1 ]] && [[ $START_SLOT -eq 0 ]]; then
    # Guard: refuse to run if live MT5 is up — use --start-slot=1 instead
    if systemctl is-active --quiet mt5-live || pgrep -f 'terminal64.exe.*live' > /dev/null 2>&1; then
        echo "ERROR: Live MT5 is running. Refusing to stop it automatically." >&2
        echo "       Use --start-slot=1 to run on a worker prefix (live MT5 untouched)." >&2
        echo "       Or stop live first: sudo systemctl stop mt5-live && pkill -f 'terminal64.exe.*live'" >&2
        exit 1
    fi
    # Live is already down — proceed with sequential mode
    cleanup() {
        echo ""
        echo ">>> Restarting live MT5..."
        sudo systemctl start mt5-live
    }
    trap cleanup EXIT
    echo ">>> Sequential mode — live MT5 was already stopped"
else
    echo ">>> Workers use separate prefixes — live MT5 left running"
fi

# ── CSV header ────────────────────────────────────────────────────────────────
echo "Pass,${CSV_SWEPT_HEADER},Trades,NetProfit,PF,MaxDD,WinRate,Longs" > "$RESULTS_CSV"

# ── Worker function ───────────────────────────────────────────────────────────
run_worker() {
    local WORKER_ID="$1"
    local CHUNK_FILE="$2"
    local PASS_OFFSET="$3"

    # Paths for this worker — global slot = START_SLOT+WORKER_ID-1 (or 0=legacy)
    local GLOBAL_SLOT
    local WPREFIX
    if [[ $START_SLOT -eq 0 ]] && [[ $WORKERS -eq 1 ]]; then
        # Legacy sequential: use primary .wine prefix
        GLOBAL_SLOT=0
        WPREFIX="$PRIMARY_WINE"
    else
        GLOBAL_SLOT=$(( START_SLOT + WORKER_ID - 1 ))
        WPREFIX="$HOME/.wine-mt5-${GLOBAL_SLOT}"
    fi
    local SLOT_LABEL="${GLOBAL_SLOT:-seq}"
    local W_MT5="$WPREFIX/drive_c/Program Files/MetaTrader 5"
    local W_INI="$WPREFIX/drive_c/windows/temp/tester.ini"
    local W_LOG="/tmp/mt5_optloop_w${SLOT_LABEL}.log"
    local W_CSV="/tmp/optloop_${EA_NAME}_w${SLOT_LABEL}.csv"
    local chunk_total
    chunk_total=$(wc -l < "$CHUNK_FILE")

    # Resume: skip already-completed passes; otherwise start fresh
    local skip_n=0
    if [[ "$RESUME" == "1" ]] && [[ -f "$W_CSV" ]]; then
        skip_n=$(( $(wc -l < "$W_CSV") - 1 ))
        [[ $skip_n -lt 0 ]] && skip_n=0
        echo ">>> [W${WORKER_ID}/slot${SLOT_LABEL}] Resuming from pass $((skip_n + 1)) (skipping $skip_n completed)"
    else
        echo "Pass,${CSV_SWEPT_HEADER},Trades,NetProfit,PF,MaxDD,WinRate,Longs" > "$W_CSV"
    fi

    local local_pass=0
    local _skipped=0
    while IFS= read -r line; do
        [[ "$line" != COMBO:* ]] && continue
        local combo="${line#COMBO:}"
        local_pass=$(( local_pass + 1 ))
        if [[ $_skipped -lt $skip_n ]]; then
            _skipped=$(( _skipped + 1 ))
            continue
        fi
        local pass=$(( PASS_OFFSET + local_pass ))
        local REPORT_NAME="OptLoop_${WORKER_ID}_${pass}"

        # Parse combo — pipe-separated key=value; first SWEPT_N are swept params
        local swept_vals=""
        local tester_inputs=""
        local idx=0
        IFS='|' read -ra kv_pairs <<< "$combo"
        for kv in "${kv_pairs[@]}"; do
            local key="${kv%%=*}"
            local value="${kv#*=}"
            if [[ $idx -lt $SWEPT_N ]]; then
                swept_vals+="${swept_vals:+,}${value}"
            fi
            tester_inputs+="${key}=${value}"$'\r\n'
            idx=$(( idx + 1 ))
        done

        # Progress line
        local T_PASS_START
        T_PASS_START=$(date +%s)
        printf "[W%d] %3d/%-3d  [%s] ... " \
            "$WORKER_ID" "$local_pass" "$chunk_total" "$swept_vals"

        # Write tester.ini (ASCII, no BOM, CRLF line endings)
        {
            printf '[Common]\r\nLogin=%s\r\nServer=%s\r\n\r\n' "$LOGIN" "$SERVER"
            printf '[Tester]\r\nExpert=Advisors\\%s.ex5\r\nSymbol=%s\r\nPeriod=%s\r\nModel=%s\r\n' \
                "$EA_NAME" "$SYMBOL" "$PERIOD" "$MODEL"
            printf 'FromDate=%s\r\nToDate=%s\r\n' "$FROM_DATE" "$TO_DATE"
            printf 'Deposit=10000\r\nCurrency=USD\r\nLeverage=1:100\r\nVisual=0\r\n'
            printf 'Report=%s\r\nReplaceReport=1\r\nShutdownTerminal=1\r\n' "$REPORT_NAME"
            printf '\r\n[TesterInputs]\r\n'
            printf '%s' "$tester_inputs"
        } > "$W_INI"

        # Run backtest — foreground; terminal64.exe exits when done (ShutdownTerminal=1)
        DISPLAY=:99 WINEPREFIX="$WPREFIX" \
            wine "$W_MT5/terminal64.exe" /portable \
            "/config:C:\\windows\\temp\\tester.ini" \
            >> "$W_LOG" 2>&1

        # Find report
        local REPORT=""
        for candidate in \
            "$W_MT5/${REPORT_NAME}.htm" \
            "$W_MT5/${REPORT_NAME}.html"; do
            [[ -f "$candidate" ]] && REPORT="$candidate" && break
        done

        if [[ -n "$REPORT" ]]; then
            local ROW
            ROW=$(python3 "$PARSE_PY" "$REPORT" "$pass" "$swept_vals" 2>/dev/null \
                  || echo "$pass,$swept_vals,ERR,ERR,ERR,ERR,ERR,ERR")
            echo "$ROW" >> "$W_CSV"
            local PF_VAL TRADES T_PASS_END T_PASS_SECS
            PF_VAL=$(echo "$ROW" | cut -d, -f$(( SWEPT_N + 4 )))
            TRADES=$(echo "$ROW"  | cut -d, -f$(( SWEPT_N + 2 )))
            T_PASS_END=$(date +%s)
            T_PASS_SECS=$(( T_PASS_END - T_PASS_START ))
            echo "$T_PASS_SECS" >> "/tmp/opttimes_${EA_NAME}_w${SLOT_LABEL}.txt"
            printf "trades=%-4s PF=%s  (%ds)\n" "$TRADES" "$PF_VAL" "$T_PASS_SECS"
        else
            echo "NO REPORT"
            echo "$pass,$swept_vals,,,,,," >> "$W_CSV"
            T_PASS_END=$(date +%s)
            echo "$(( T_PASS_END - T_PASS_START ))" >> "/tmp/opttimes_${EA_NAME}_w${SLOT_LABEL}.txt"
        fi

    done < "$CHUNK_FILE"
}

# ── Sequential mode (--workers=1, default) ────────────────────────────────────
if [[ $WORKERS -eq 1 ]]; then
    echo ">>> Sequential mode — $TOTAL passes"
    echo ""
    grep '^COMBO:' "$COMBOS_FILE" > "/tmp/optgrid_chunk_${EA_NAME}_1.txt"
    run_worker 1 "/tmp/optgrid_chunk_${EA_NAME}_1.txt" 0
    MERGE_SLOT=$(( START_SLOT > 0 ? START_SLOT : 0 ))
    tail -n +2 "/tmp/optloop_${EA_NAME}_w${MERGE_SLOT}.csv" >> "$RESULTS_CSV"

# ── Parallel mode (--workers=N) ───────────────────────────────────────────────
else
    echo ">>> Parallel mode — $WORKERS workers"

    ALLCOMBOS_FILE="/tmp/optgrid_allcombos_${EA_NAME}.txt"
    grep '^COMBO:' "$COMBOS_FILE" > "$ALLCOMBOS_FILE"
    ACTIVE_COMBOS_FILE="$ALLCOMBOS_FILE"

    # ── Resume: filter out already-done combos across all worker CSVs ──────────
    DONE_COMBINED_CSV="/tmp/optloop_${EA_NAME}_done_combined.csv"
    if [[ "$RESUME" == "1" ]]; then
        echo ">>> Resume: scanning existing worker CSVs for completed combos..."
        SWEPT_N=$(echo "$CSV_SWEPT_HEADER" | tr ',' '\n' | wc -l)
        python3 - "$EA_NAME" "$SWEPT_N" "$CSV_SWEPT_HEADER" "$ALLCOMBOS_FILE" << 'PYEOF'
import sys, csv, glob
from pathlib import Path

ea, swept_n, swept_hdr, allcombos_file = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4]
done_combos = {}  # combo_key -> row (deduplicated)
header = None

for f in sorted(glob.glob(f"/tmp/optloop_{ea}_w*.csv")):
    try:
        with open(f) as csvf:
            rows = list(csv.reader(csvf))
        if len(rows) < 2:
            continue
        if header is None:
            header = rows[0]
        for row in rows[1:]:
            if len(row) < swept_n + 1:
                continue
            key = tuple(row[1:swept_n + 1])
            if key not in done_combos:
                done_combos[key] = row
    except Exception as e:
        print(f"  Warning: {f}: {e}", file=sys.stderr)

# Write combined done CSV
done_csv = f"/tmp/optloop_{ea}_done_combined.csv"
with open(done_csv, "w", newline="") as out:
    w = csv.writer(out)
    if header:
        w.writerow(header)
    for row in done_combos.values():
        w.writerow(row)
print(f"  {len(done_combos)} combos already done → {done_csv}")

# Filter combo list to only remaining combos
remaining = []
with open(allcombos_file) as f:
    for line in f:
        line = line.strip()
        if not line.startswith("COMBO:"):
            continue
        pairs = line[6:].split("|")[:swept_n]
        vals = tuple(p.split("=", 1)[1] for p in pairs)
        if vals not in done_combos:
            remaining.append(line)

remaining_file = f"/tmp/optgrid_remaining_{ea}.txt"
Path(remaining_file).write_text("\n".join(remaining) + "\n")
print(f"  {len(remaining)} combos remaining → {remaining_file}")
PYEOF
        REMAINING_FILE="/tmp/optgrid_remaining_${EA_NAME}.txt"
        REMAINING_TOTAL=$(grep -c '^COMBO:' "$REMAINING_FILE" || echo 0)
        if [[ "$REMAINING_TOTAL" -eq 0 ]]; then
            echo ">>> All combos already done — nothing to run."
            # Still produce final merged CSV
            cp "$DONE_COMBINED_CSV" "$RESULTS_CSV" 2>/dev/null || true
            ACTIVE_COMBOS_FILE=""
        else
            ACTIVE_COMBOS_FILE="$REMAINING_FILE"
        fi
        # Workers run fresh on remaining combos — no per-worker skip needed
        RESUME=0
        # Clear old per-worker CSVs so workers write fresh (done data is in done_combined)
        for i in $(seq 1 $WORKERS); do
            GSLOT=$(( START_SLOT > 0 ? START_SLOT + i - 1 : i ))
            rm -f "/tmp/optloop_${EA_NAME}_w${GSLOT}.csv"
        done
    fi

    if [[ -n "$ACTIVE_COMBOS_FILE" ]]; then
        ACTIVE_TOTAL=$(grep -c '^COMBO:' "$ACTIVE_COMBOS_FILE" || echo 0)
        CHUNK_SIZE=$(( (ACTIVE_TOTAL + WORKERS - 1) / WORKERS ))
        echo ">>> ~${CHUNK_SIZE} combos per worker | estimated ~$(( CHUNK_SIZE * 35 / 60 )) min"
        echo ""

        # Split remaining combos into N chunk files
        for i in $(seq 1 $WORKERS); do
            start=$(( (i - 1) * CHUNK_SIZE + 1 ))
            end=$(( i * CHUNK_SIZE ))
            sed -n "${start},${end}p" "$ACTIVE_COMBOS_FILE" \
                > "/tmp/optgrid_chunk_${EA_NAME}_${i}.txt"
        done

        # Launch all workers in background
        declare -a PIDS=()
        for i in $(seq 1 $WORKERS); do
            OFFSET=$(( (i - 1) * CHUNK_SIZE ))
            GSLOT=$(( START_SLOT > 0 ? START_SLOT + i - 1 : i ))
            run_worker "$i" "/tmp/optgrid_chunk_${EA_NAME}_${i}.txt" "$OFFSET" \
                > "/tmp/optlog_${EA_NAME}_w${GSLOT}.txt" 2>&1 &
            PIDS+=($!)
            echo "  [W${i}/slot${GSLOT}] PID=${PIDS[-1]}  log: /tmp/optlog_${EA_NAME}_w${GSLOT}.txt"
        done

        echo ""
        echo ">>> Monitor workers:"
        for i in $(seq 1 $WORKERS); do
            GSLOT=$(( START_SLOT > 0 ? START_SLOT + i - 1 : i ))
            echo "    tail -2 /tmp/optlog_${EA_NAME}_w${GSLOT}.txt"
        done
        echo ""

        wait "${PIDS[@]}"
        echo ">>> All workers done. Merging..."
        echo ""

        for i in $(seq 1 $WORKERS); do
            GSLOT=$(( START_SLOT > 0 ? START_SLOT + i - 1 : i ))
            echo "  --- Worker $i (slot $GSLOT) last output ---"
            tail -3 "/tmp/optlog_${EA_NAME}_w${GSLOT}.txt" 2>/dev/null | sed 's/^/    /'
        done
        echo ""
    fi

    # Merge: previously done rows + new worker rows
    if [[ -f "$DONE_COMBINED_CSV" ]]; then
        tail -n +2 "$DONE_COMBINED_CSV" >> "$RESULTS_CSV" 2>/dev/null || true
    fi
    if [[ -n "$ACTIVE_COMBOS_FILE" ]]; then
        for i in $(seq 1 $WORKERS); do
            GSLOT=$(( START_SLOT > 0 ? START_SLOT + i - 1 : i ))
            tail -n +2 "/tmp/optloop_${EA_NAME}_w${GSLOT}.csv" >> "$RESULTS_CSV" 2>/dev/null || true
        done
    fi
fi

# ── Final results ─────────────────────────────────────────────────────────────
RESULT_ROWS=$(tail -n +2 "$RESULTS_CSV" | wc -l)
echo ""
echo "=== OPTIMIZATION COMPLETE ==="
echo "  Passes:   $TOTAL"
echo "  Results:  $RESULT_ROWS rows"
echo "  CSV:      $RESULTS_CSV"
echo ""
echo "Top 10 by Profit Factor:"
echo ""
tail -n +2 "$RESULTS_CSV" \
    | sort -t, -k${PF_COL} -rn \
    | head -10 \
    | awk -F, -v hdr="Pass,${CSV_SWEPT_HEADER},Trades,NetProfit,PF,MaxDD,WinRate" 'BEGIN{
        n=split(hdr,h,",")
        for(i=1;i<=n;i++) printf "%-14s", h[i]
        print ""
        for(i=1;i<=n;i++) printf "%-14s", "-----------"
        print ""
    }{
        n=split($0,f,",")
        for(i=1;i<=n-1;i++) printf "%-14s", f[i]
        print ""
    }'
