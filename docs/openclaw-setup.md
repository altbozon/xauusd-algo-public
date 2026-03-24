# OpenClaw on Oracle ARM64 — MT5 Monitoring via Telegram

How to run OpenClaw on the same free Oracle VPS as MT5, and use it to monitor your EA from your phone.

> **Part of the XAUUSD algo series.** This guide assumes you've completed the [MT5 VPS setup](vps-setup.md) first.

---

## Why

Once MT5 is running headlessly via systemd, you have no easy way to check on it without opening a terminal. OpenClaw connects to Telegram and lets you ask in plain language:

- "Is MT5 still running?"
- "Show me the last 30 lines of today's journal"
- "How much RAM is being used?"

All from your phone, no laptop needed.

---

## Why the same VPS

- Oracle ARM64 Always Free: 4 cores, 24 GB RAM
- MT5 + one EA uses < 2 GB RAM
- OpenClaw + AI model uses ~2–4 GB RAM
- Plenty of headroom, zero extra cost

---

## Prerequisites

- Oracle ARM64 VPS with Ubuntu 24.04 ([part 1 of this series](vps-setup.md))
- Telegram account
- API key for an AI model (Claude, OpenAI, etc.)

Install Docker:

```bash
sudo apt update
sudo apt install -y docker.io docker-compose-v2
sudo usermod -aG docker ubuntu
newgrp docker
```

---

## Install OpenClaw

```bash
git clone https://github.com/openclaw/openclaw.git
cd openclaw
./scripts/docker/setup.sh
```

The setup script creates the config structure and `docker-compose.yml` for ARM64. It will ask for your AI API key during setup.

---

## Start the gateway

Use the provided `docker-compose.openclaw.yml` from this repo (it includes the MT5 log volume mounts and ARM64 platform setting):

```bash
cp docker-compose.openclaw.yml ~/openclaw/
cd ~/openclaw
docker compose -f docker-compose.yml -f docker-compose.openclaw.yml up -d openclaw-gateway
```

Or if you're using OpenClaw's default compose file, just ensure `restart: always` is set on the gateway service.

Verify it's running:

```bash
docker compose logs -f
```

---

## Connect Telegram

**1. Create a bot via @BotFather**

Open Telegram → search `@BotFather` → send `/newbot` → follow prompts. Save the token:
```
123456789:ABCdefGhIJKlmNoPQRsTUVwxyZ
```

**2. Add the channel**

```bash
docker compose run --rm openclaw-cli channels add --channel telegram --token "YOUR_TOKEN"
```

**3. Pair your account**

Open your new bot in Telegram and send any message. Then approve the pairing:

```bash
docker compose run --rm openclaw-cli pairing approve telegram YOUR_CODE
```

**4. Lock it down (important)**

Edit `~/.openclaw/openclaw.json` and set `dmPolicy` to `allowlist`, adding your Telegram user ID to `allowFrom`. Then restart:

```bash
docker compose restart openclaw-gateway
```

This ensures only you can send commands to the agent.

---

## Deploy the MT5 health check script

Copy the script to the VPS and make it executable:

```bash
# From your Mac
scp scripts/check_mt5.sh ubuntu@100.x.x.x:~/scripts/check_mt5.sh
ssh ubuntu@100.x.x.x "chmod +x ~/scripts/check_mt5.sh"
```

Test it directly:

```bash
~/scripts/check_mt5.sh 20
```

You should see: service status, process PID, last 20 journal lines, RAM usage.

---

## Using it from Telegram

Once paired, open your bot and try:

**Check MT5 status:**
> "Run the MT5 health check script and show me the output"

**Check journal only:**
> "Show me the last 50 lines of today's MT5 journal"

**Check if a trade is open:**
> "Read today's MT5 journal and tell me if there are any open positions"

**Check resources:**
> "What's the current RAM and CPU usage on the server?"

OpenClaw executes the necessary commands and replies in the chat. No terminal needed.

---

## MT5 + OpenClaw coexistence

| Scenario | MT5 | OpenClaw |
|----------|-----|----------|
| Normal operation | Running (systemd) | Running (Docker) |
| Running a backtest | Stopped (`systemctl stop mt5-live`) | Still running |
| VPS reboot | Restarts automatically | Restarts automatically |
| Manual MT5 kill | Stays stopped (`Restart=no`) | Stays running (`restart: always`) |

The two services are fully independent. Killing MT5 for a backtest doesn't affect OpenClaw.

---

## Tailscale + OpenClaw: two levels of access

| Tool | Use case |
|------|----------|
| Tailscale + SSH | Full server access for development, maintenance, backtest runs |
| OpenClaw via Telegram | Quick status checks from phone, no terminal needed |

Day-to-day, Telegram handles 90% of the checks. SSH is for when you actually need to change something.

---

## References

- [OpenClaw GitHub](https://github.com/openclaw/openclaw)
- [MT5 VPS setup guide](vps-setup.md)
- [Hangover Wine (ARM64)](https://github.com/AndreRH/hangover)
