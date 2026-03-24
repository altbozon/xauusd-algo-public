# xauusd-algo-public

XAUUSD M1 algorithmic trading on a free Oracle ARM64 VPS — source code, backtest runner, and results for EA versions I'm done iterating on.

## What's here

| Path | Contents |
|------|----------|
| `ea/` | MQL5 source code for retired EA versions (v29, v30) |
| `scripts/backtest_runner.ps1` | PowerShell batch backtest runner (Windows MT5) |
| `docs/vps-setup.md` | Full guide: MT5 on Oracle ARM64 + Wine (Hangover) |
| `results/backtest_summary.md` | Backtest results table + key lessons |

## Setup

Running MT5 on ARM64 requires [Hangover 11.4](https://github.com/AndreRH/hangover) — plain Wine crashes due to JIT-within-JIT conflicts with MQL5's VM. See [docs/vps-setup.md](docs/vps-setup.md) for the full walkthrough.

## Backtest results

All tests: $10K deposit · 1:100 leverage · XAUUSD · 1-year window · RoboForex-ECN · Oracle ARM64 VPS

| Version | Net Profit | PF   | Max DD | Win Rate | Notes |
|---------|-----------|------|--------|----------|-------|
| v29     | $4,224    | 2.96 | 2.13%  | 66.3%    | ATR SL, 15-pip ceiling |
| v30     | $4,992    | 2.91 | 4.05%  | 80.2%    | Raised ceiling to 35 pips |

v28 (PF 10.65, $20K profit) was discarded — Bar[0] repainting and no stop-loss made results unrealistic. See [results/backtest_summary.md](results/backtest_summary.md).

## EA not included

The current live version is not published here while I'm still trading it.

## Private repo

The full private repo with all versions, configs, and sync scripts is at [altbozon/xauusd-algo](https://github.com/altbozon/xauusd-algo) (private).

## Related

- Article: *Running MT5 on a free Oracle ARM64 VPS* — coming soon
- Article: *What 30+ EA backtests on XAUUSD taught me* — coming soon
