# Secure VPS Setup

Secures a fresh Ubuntu/Debian VPS with Tailscale-only SSH and public web ports.

## What it does

- **SSH**: Blocked from public internet, only accessible via Tailscale
- **Ports 80/443**: Open to public (for websites)
- **All other ports**: Tailscale-only (databases, admin panels, etc.)
- **Docker**: Installed with log rotation
- **Security updates**: Automatic
- **Swap**: 2GB (if none exists)

## Prerequisites

1. Fresh Ubuntu or Debian server
2. Tailscale installed and connected via the server's **Tailscale IP**

```bash
# Install Tailscale
curl -fsSL https://tailscale.com/install.sh | sh
sudo tailscale up --ssh

# SSH in via Tailscale IP (find it with: tailscale ip -4)
ssh root@<tailscale-ip>
```

## Usage

SSH into your server **via Tailscale**, then run:

```bash
curl -fsSL https://raw.githubusercontent.com/tetrix-dev/secure-vps-setup/main/setup.sh | sudo bash
```

## Security Model

| Port | Access |
|------|--------|
| 22 (SSH) | Tailscale only |
| 80, 443 | Public |
| Everything else | Tailscale only |

**Example**: Run nginx on port 80 (public), admin panel on port 8080 (Tailscale-only).

## Warning

Ports 80 and 443 are **public**. Only expose services intended for public access on these ports. For private services (admin panels, databases, dev tools), use any other port — they'll only be accessible via Tailscale.
