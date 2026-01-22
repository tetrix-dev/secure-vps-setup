#!/bin/bash
# =============================================================================
# Secure VPS Setup Script
# =============================================================================
#
# Secures a fresh Ubuntu/Debian server with:
#   - Tailscale-only SSH (no public SSH access)
#   - Public ports 80/443 for web hosting
#   - All other ports blocked from public internet
#   - Docker with log rotation
#   - Automatic security updates
#   - 2GB swap file
#
# PREREQUISITES:
#   1. Tailscale installed and connected: https://tailscale.com/download
#   2. SSH'd into server via Tailscale IP (not public IP!)
#
# =============================================================================
#
#   WARNING: Ports 80 and 443 are PUBLIC!
#
#   Only run services intended for public access on these ports.
#   For private services (admin panels, databases, dev tools), use any
#   other port (8080, 3000, etc.) — they'll only be accessible via Tailscale.
#
# =============================================================================

set -e  # Exit on any error

# -----------------------------------------------------------------------------
# Colors for output
# -----------------------------------------------------------------------------
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

log_info() { echo -e "${GREEN}[INFO]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }

# -----------------------------------------------------------------------------
# Display warning banner
# -----------------------------------------------------------------------------
echo ""
echo -e "${CYAN}=============================================================================${NC}"
echo -e "${CYAN}                        SECURE VPS SETUP                                    ${NC}"
echo -e "${CYAN}=============================================================================${NC}"
echo ""
echo -e "${YELLOW}This script will configure your server with:${NC}"
echo ""
echo "  - SSH only via Tailscale (public SSH blocked)"
echo "  - Ports 80/443 open for public web traffic"
echo "  - All other ports Tailscale-only"
echo "  - Docker with log rotation"
echo "  - Automatic security updates"
echo "  - 2GB swap file"
echo ""
echo -e "${RED}=============================================================================${NC}"
echo -e "${RED}  WARNING: Ports 80 and 443 will be PUBLIC!                                 ${NC}"
echo -e "${RED}                                                                            ${NC}"
echo -e "${RED}  Only expose services meant for public access on these ports.              ${NC}"
echo -e "${RED}  For private services, use other ports (8080+) — Tailscale only.           ${NC}"
echo -e "${RED}=============================================================================${NC}"
echo ""

# -----------------------------------------------------------------------------
# Pre-flight checks
# -----------------------------------------------------------------------------
log_info "Running pre-flight checks..."

# Check if running as root or with sudo
if [ "$EUID" -ne 0 ]; then
    log_error "Please run with sudo: sudo ./setup.sh"
    exit 1
fi

# Check if Tailscale is installed and connected
if ! command -v tailscale &> /dev/null; then
    log_error "Tailscale is not installed. Please install it first:"
    echo ""
    echo "  curl -fsSL https://tailscale.com/install.sh | sh"
    echo "  sudo tailscale up --ssh"
    echo ""
    exit 1
fi

if ! tailscale status &> /dev/null; then
    log_error "Tailscale is not connected. Please run:"
    echo ""
    echo "  sudo tailscale up --ssh"
    echo ""
    exit 1
fi

TAILSCALE_IP=$(tailscale ip -4)
log_info "Tailscale connected with IP: $TAILSCALE_IP"

# Detect distro (ubuntu or debian)
if [ -f /etc/os-release ]; then
    . /etc/os-release
    DISTRO_ID="$ID"
    DISTRO_CODENAME="$VERSION_CODENAME"
else
    log_error "Cannot detect Linux distribution. /etc/os-release not found."
    exit 1
fi

if [ "$DISTRO_ID" != "ubuntu" ] && [ "$DISTRO_ID" != "debian" ]; then
    log_error "This script only supports Ubuntu and Debian. Detected: $DISTRO_ID"
    exit 1
fi

log_info "Detected distribution: $DISTRO_ID $DISTRO_CODENAME"

# Confirm with user
echo ""
log_warn "Make sure you're connected via Tailscale SSH (IP: $TAILSCALE_IP)"
log_warn "If you're connected via public IP, you will be LOCKED OUT!"
echo ""
read -p "Are you connected via Tailscale and ready to proceed? (yes/no): " CONFIRM

if [ "$CONFIRM" != "yes" ]; then
    log_info "Aborted. Connect via Tailscale first, then run again."
    exit 0
fi

# =============================================================================
# STEP 1: System Updates
# =============================================================================
log_info "Step 1/4: Updating system packages..."

export DEBIAN_FRONTEND=noninteractive

# Prevent interactive prompts during upgrades
if [ -d /etc/needrestart ]; then
    mkdir -p /etc/needrestart/conf.d
    echo '$nrconf{restart} = "a";' > /etc/needrestart/conf.d/no-prompt.conf
fi

apt-get update
apt-get upgrade -y

log_info "Installing essential tools (git, nano)..."
apt-get install -y git nano

# Configure automatic security updates
log_info "Configuring automatic security updates..."

apt-get install -y unattended-upgrades

cat > /etc/apt/apt.conf.d/50unattended-upgrades << 'EOF'
Unattended-Upgrade::Allowed-Origins {
    "${distro_id}:${distro_codename}-security";
};
Unattended-Upgrade::AutoFixInterruptedDpkg "true";
Unattended-Upgrade::Remove-Unused-Dependencies "true";
EOF

cat > /etc/apt/apt.conf.d/20auto-upgrades << 'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT::Periodic::AutocleanInterval "7";
EOF

systemctl enable unattended-upgrades
systemctl start unattended-upgrades

log_info "Automatic security updates configured"

# =============================================================================
# STEP 2: Install Docker
# =============================================================================
log_info "Step 2/4: Installing Docker..."

apt-get install -y ca-certificates curl gnupg

install -m 0755 -d /etc/apt/keyrings
curl -fsSL "https://download.docker.com/linux/$DISTRO_ID/gpg" -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc

echo \
  "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/$DISTRO_ID \
  $DISTRO_CODENAME stable" | \
  tee /etc/apt/sources.list.d/docker.list > /dev/null

apt-get update
apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin

log_info "Configuring Docker daemon with log rotation..."

mkdir -p /etc/docker
cat > /etc/docker/daemon.json << 'EOF'
{
    "log-driver": "json-file",
    "log-opts": {
        "max-size": "10m",
        "max-file": "3"
    }
}
EOF

systemctl restart docker

if [ -n "$SUDO_USER" ]; then
    usermod -aG docker "$SUDO_USER"
    log_info "Added $SUDO_USER to docker group (re-login required)"
fi

log_info "Docker installed and configured"

# =============================================================================
# STEP 3: Configure iptables (Firewall)
# =============================================================================
log_info "Step 3/4: Configuring firewall..."

echo iptables-persistent iptables-persistent/autosave_v4 boolean true | debconf-set-selections
echo iptables-persistent iptables-persistent/autosave_v6 boolean true | debconf-set-selections
apt-get install -y iptables-persistent

# -----------------------------------------------------------------------------
# IPv4 Rules
# -----------------------------------------------------------------------------
log_info "Configuring IPv4 firewall rules..."

iptables -F INPUT
iptables -F FORWARD

# Allow loopback
iptables -A INPUT -i lo -j ACCEPT

# Allow established connections
iptables -A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT

# Allow ICMP (ping)
iptables -A INPUT -p icmp -j ACCEPT

# Allow all Tailscale traffic
iptables -A INPUT -i tailscale0 -j ACCEPT

# Allow Tailscale UDP port
iptables -A INPUT -p udp --dport 41641 -j ACCEPT

# Allow public web traffic (80/443)
iptables -A INPUT -p tcp --dport 80 -j ACCEPT
iptables -A INPUT -p tcp --dport 443 -j ACCEPT

# Allow Docker forwarding
iptables -I FORWARD -s 172.16.0.0/12 -j ACCEPT
iptables -I FORWARD -d 172.16.0.0/12 -j ACCEPT

# Default DROP everything else
iptables -P INPUT DROP
iptables -P FORWARD DROP
iptables -P OUTPUT ACCEPT

# -----------------------------------------------------------------------------
# IPv6 Rules
# -----------------------------------------------------------------------------
log_info "Configuring IPv6 firewall rules..."

ip6tables -F INPUT
ip6tables -F FORWARD
ip6tables -A INPUT -i lo -j ACCEPT
ip6tables -A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
ip6tables -A INPUT -p ipv6-icmp -j ACCEPT
ip6tables -A INPUT -i tailscale0 -j ACCEPT
ip6tables -P INPUT DROP
ip6tables -P FORWARD DROP
ip6tables -P OUTPUT ACCEPT

# -----------------------------------------------------------------------------
# Docker-specific Rules (DOCKER-USER chain)
# -----------------------------------------------------------------------------
log_info "Configuring Docker firewall rules..."

iptables -F DOCKER-USER 2>/dev/null || true

# Allow established connections
iptables -I DOCKER-USER -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN

# Allow Tailscale traffic to containers
iptables -I DOCKER-USER -i tailscale0 -j RETURN

# Allow Docker internal traffic
iptables -I DOCKER-USER -i docker0 -j RETURN
iptables -I DOCKER-USER -s 172.16.0.0/12 -j RETURN
iptables -I DOCKER-USER -i br-+ -j RETURN

# Allow public web traffic to Docker containers
iptables -A DOCKER-USER -p tcp --dport 80 -j RETURN
iptables -A DOCKER-USER -p tcp --dport 443 -j RETURN

# Block everything else to Docker containers
iptables -A DOCKER-USER -j DROP

# -----------------------------------------------------------------------------
# Save rules
# -----------------------------------------------------------------------------
log_info "Saving firewall rules..."

iptables-save > /etc/iptables/rules.v4
ip6tables-save > /etc/iptables/rules.v6

log_info "Firewall configured"

# =============================================================================
# STEP 4: Create Swap File
# =============================================================================
log_info "Step 4/4: Configuring swap..."

if [ ! -f /swapfile ] && [ "$(swapon --show | wc -l)" -eq 0 ]; then
    fallocate -l 2G /swapfile
    chmod 600 /swapfile
    mkswap /swapfile
    swapon /swapfile

    grep -qxF '/swapfile none swap sw 0 0' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
    grep -qxF 'vm.swappiness=10' /etc/sysctl.conf || echo 'vm.swappiness=10' >> /etc/sysctl.conf
    sysctl vm.swappiness=10

    log_info "2GB swap file created"
else
    log_info "Swap already exists, skipping"
fi

# =============================================================================
# COMPLETE
# =============================================================================

echo ""
echo -e "${GREEN}=============================================================================${NC}"
echo -e "${GREEN}                         SETUP COMPLETE!                                    ${NC}"
echo -e "${GREEN}=============================================================================${NC}"
echo ""
echo "Your server is now configured with:"
echo ""
echo "  - Automatic security updates"
echo "  - Docker with log rotation"
echo "  - SSH: Tailscale only (public SSH blocked)"
echo "  - Ports 80/443: Public (for web hosting)"
echo "  - All other ports: Tailscale only"
echo ""
echo -e "Tailscale IP: ${CYAN}$TAILSCALE_IP${NC}"
echo ""
echo -e "${YELLOW}=============================================================================${NC}"
echo -e "${YELLOW}  REMINDER: Only expose public services on ports 80/443!                    ${NC}"
echo -e "${YELLOW}  Private services should use other ports (accessible via Tailscale).       ${NC}"
echo -e "${YELLOW}=============================================================================${NC}"
echo ""

if [ -n "$SUDO_USER" ]; then
    log_warn "Log out and back in for docker group changes to take effect."
fi
