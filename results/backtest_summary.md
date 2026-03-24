# Backtest Results Summary — XAUUSD M1

All backtests: $10,000 deposit · 1:100 leverage · RoboForex-ECN · 1-year window · Model=1 (1-min OHLC) · Oracle ARM64 VPS

## Version history

| Version | Net Profit | PF   | Max DD | Win Rate | Status   | Key Change |
|---------|-----------|------|--------|----------|----------|------------|
| v28     | $20,680   | 10.65| 8.82%  | ~100%    | Retired  | No SL + Bar[0] repainting — results not valid in live |
| v29     | $4,224    | 2.96 | 2.13%  | 66.3%    | Retired  | ATR SL added; 15-pip ceiling always binding |
| v30     | $4,992    | 2.91 | 4.05%  | 80.2%    | Retired  | Raised pip ceiling to 35 |

## Why v28 is not included

v28 backtested at $20,680 profit / PF 10.65 but was **discarded**:
- `CopyBuffer(..., 0, 0, 1)` and `iClose(..., 0)` read the current forming bar — signal can appear mid-bar and repaint
- No stop-loss: a sustained move bleeds until a 3.9% kill switch fires
- Backtester flatters no-SL strategies with OHLC data (doesn't simulate worst intrabar tick path)

## Key lessons

- `Model=4` (real ticks) failed — RoboForex tick server times out over 1-year range on ARM64 VPS; use `Model=1`
- `Period=` must be numeric (`1` for M1, `5` for M5) — string like `M1` silently breaks ini parsing
- tester.ini must be **ASCII, no BOM** — any BOM causes MT5 to silently ignore the file
- `/portable` flag is **required** — without it MT5 ignores the `[Tester]` section entirely
- Must stop live MT5 before running backtest (same Wine prefix can't run two MT5 instances)
