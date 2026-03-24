# Running MT5 on a Free Oracle ARM64 VPS

How to run MetaTrader 5 (Strategy Tester + live EA) on an Oracle Cloud ARM64 instance using Wine.

## Stack

| Component | Version / Detail |
|-----------|-----------------|
| VPS | Oracle Cloud ARM64 (Ampere Altra, 4 cores, 24 GB RAM) — Always Free tier |
| OS | Ubuntu 24.04 (aarch64) |
| Wine | Hangover 11.4 (native ARM64 Wine + Box64 backend) |
| MT5 | Build 5687, Windows 11 mode |

---

## Why Hangover, not plain Wine?

MT5's MQL5 VM does internal JIT compilation. Running it under plain Box64 + Wine causes a JIT-within-JIT crash. Hangover 11.4 solves this by running x86_64 code natively via its ARM64 backend.

**What didn't work:**

| Attempt | Why it failed |
|---------|--------------|
| Plain Box64 + Wine 9/10/11 | JIT-within-JIT crash |
| Wine 9.0 | MT5 detects "unstable Wine", disables Strategy Tester |
| Wine 11 without Hangover | `NtQueryInformationProcess` exposes Box64 as a debugger — MT5 shows warning |
| Old `~/.wine` prefix with new Hangover | Old prefix had x86_64 DLLs; Hangover needs ARM64 DLLs — wineboot crashed |

---

## Installation

### 1. Install Hangover 11.4 (Ubuntu 24.04)

```bash
cd /tmp
wget https://github.com/AndreRH/hangover/releases/download/hangover-11.4/hangover_11.4_ubuntu2404_noble_arm64.tar -O hangover.tar
tar xf hangover.tar

# Remove conflicting packages first
sudo dpkg -r fonts-wine libwine wine64 2>/dev/null
sudo apt remove -y wine64 libwine 2>/dev/null

# Install Hangover
sudo apt install -y ./hangover-libwow64fex_11.4_arm64.deb
sudo apt install -y ./hangover-libarm64ecfex_11.4_arm64.deb
sudo apt install -y ./hangover-wowbox64_11.4_arm64.deb
sudo apt install -y ./hangover-wine_11.4~noble_arm64.deb

# Verify
wine --version  # should show: wine-11.4 (Hangover)
```

### 2. Create a clean Wine prefix

```bash
# Wipe any old prefix (back up EA files first!)
rm -rf ~/.wine

# Init fresh prefix
DISPLAY=:10.0 WINEPREFIX=/home/ubuntu/.wine WINEARCH=win64 wine wineboot --init

# Verify kernel32.dll is ARM64 (not x86_64)
file ~/.wine/drive_c/windows/system32/kernel32.dll
# → PE32+ executable (DLL) Aarch64  ✅
```

### 3. Install MT5

```bash
cd ~
wget https://download.mql5.com/cdn/web/metaquotes.software.corp/mt5/mt5setup.exe
DISPLAY=:10.0 WINEPREFIX=/home/ubuntu/.wine wine mt5setup.exe /auto
# Wait ~60 seconds
```

---

## Running a backtest

### tester.ini (working config)

File: `~/.wine/drive_c/windows/temp/tester.ini`
**Encoding: ASCII, no BOM** (critical — any BOM silently breaks parsing)

```ini
[Common]
Login=YOUR_LOGIN
Server=YOUR_BROKER_SERVER

[Tester]
Expert=Advisors\your_ea.ex5
Symbol=XAUUSD
Period=1
Model=1
FromDate=2025.01.01
ToDate=2026.01.01
Deposit=10000
Currency=USD
Leverage=1:100
Visual=0
Report=BacktestReport
ReplaceReport=1
ShutdownTerminal=1
```

### Launch command

```bash
DISPLAY=:10.0 WINEPREFIX=/home/ubuntu/.wine nohup wine \
  "/home/ubuntu/.wine/drive_c/Program Files/MetaTrader 5/terminal64.exe" \
  /portable \
  "/config:C:\\windows\\temp\\tester.ini" \
  > /tmp/mt5_tester.log 2>&1 &
```

**The `/portable` flag is required.** Without it, MT5 ignores the `[Tester]` section entirely — this is the most common gotcha.

---

## Running MT5 live (auto-start on boot)

### 1. Install Xvfb (virtual display)

```bash
sudo apt install -y xvfb
```

### 2. Create systemd services

`/etc/systemd/system/xvfb-mt5.service`:
```ini
[Unit]
Description=Xvfb virtual display for MT5
After=network.target

[Service]
ExecStart=/usr/bin/Xvfb :99 -screen 0 1024x768x24
Restart=always
User=ubuntu

[Install]
WantedBy=multi-user.target
```

`/etc/systemd/system/mt5-live.service`:
```ini
[Unit]
Description=MetaTrader 5 Live
After=xvfb-mt5.service
Requires=xvfb-mt5.service

[Service]
User=ubuntu
ExecStart=/home/ubuntu/start-mt5-live.sh
Restart=no
Environment=DISPLAY=:99
Environment=WINEPREFIX=/home/ubuntu/.wine

[Install]
WantedBy=multi-user.target
```

`/home/ubuntu/start-mt5-live.sh`:
```bash
#!/bin/bash
DISPLAY=:99 WINEPREFIX=/home/ubuntu/.wine wine \
  "/home/ubuntu/.wine/drive_c/Program Files/MetaTrader 5/terminal64.exe" \
  /portable \
  "/config:C:\\windows\\temp\\live.ini"
```

```bash
chmod +x /home/ubuntu/start-mt5-live.sh
sudo systemctl enable xvfb-mt5 mt5-live
sudo systemctl start xvfb-mt5 mt5-live
```

`Restart=no` on `mt5-live` means killing it manually (e.g. for a backtest) won't trigger an auto-restart.

---

## Key gotchas

| Issue | Fix |
|-------|-----|
| `/portable` flag missing | MT5 ignores `[Tester]` section — always include it |
| `Period=M1` in ini | Must be numeric: `Period=1` |
| UTF-8/UTF-16 ini encoding | Use ASCII, no BOM — any BOM breaks parsing silently |
| `Model=4` (real ticks) | Tick server often times out over 1-year range — use `Model=1` |
| Old `~/.wine` prefix | Wipe and recreate clean — accumulated DLL overrides break Hangover |
| Two MT5 instances | Can't run backtest while live MT5 is running (same Wine prefix) — `sudo systemctl stop mt5-live` first |
| VPS unreachable | Check Tailscale is running on your local machine (VPS IP is Tailscale-only) |
| RDP session crash | Stale xfce4 sessions block new connections — reboot VPS to clear |

---

## References

- [Hangover GitHub](https://github.com/AndreRH/hangover)
- [Oracle Cloud Always Free](https://www.oracle.com/cloud/free/)
- [MT5 download](https://www.metatrader5.com/en/download)
