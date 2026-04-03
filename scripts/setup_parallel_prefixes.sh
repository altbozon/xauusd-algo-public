#!/bin/bash
# setup_parallel_prefixes.sh — One-time setup of parallel Wine prefixes for MT5 backtesting
#
# Usage: bash ~/scripts/setup_parallel_prefixes.sh [N]
#   N = number of worker prefixes to create (default: 4)
#
# Creates ~/.wine-mt5-1 … ~/.wine-mt5-N as copies of ~/.wine
# Each prefix is fully independent — no data collision between parallel backtests.
#
# Disk: ~13GB per prefix. 4 prefixes = ~52GB. Run `df -h ~` first to confirm space.

set -euo pipefail

N=${1:-4}
SOURCE="$HOME/.wine"

echo ">>> Setting up $N parallel Wine prefixes (source: $SOURCE)"
echo ">>> Disk required: ~$(( N * 13 ))GB"
echo ""

df -h "$HOME" | tail -1 | awk '{printf ">>> Disk available: %s of %s\n", $4, $2}'
echo ""

for i in $(seq 1 $N); do
    prefix="$HOME/.wine-mt5-$i"

    if [[ -d "$prefix" ]]; then
        echo "  [✓] ~/.wine-mt5-$i already exists — skipping"
        continue
    fi

    echo "  [→] Creating ~/.wine-mt5-$i (~13GB, may take 2–3 min)..."
    cp -r "$SOURCE" "$prefix"
    echo "  [✓] ~/.wine-mt5-$i ready ($(du -sh "$prefix" | cut -f1))"
done

echo ""
echo ">>> Done. Prefixes ready:"
ls -d "$HOME"/.wine-mt5-* 2>/dev/null | while read p; do
    echo "    $p ($(du -sh "$p" 2>/dev/null | cut -f1))"
done
echo ""
echo ">>> Use with: run_optimize_loop.sh <ea> <symbol> <period> <from> <to> --workers=$N"
