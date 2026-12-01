#!/usr/bin/env bash
# =============================================================================
# CSC cPouta Production Deployment Script (Ubuntu 24.04)
# Interactive AI Tutor (OAMK)
# =============================================================================
set -euo pipefail

APP_DIR="${APP_DIR:-$HOME/interactive-ai-tutor}"
REPO_URL="${REPO_URL:-https://github.com/mopsipriv/interactive-ai-tutor.git}"

echo "=== 1. Ensuring 4GB swapfile (OOM protection for 4GB RAM VMs) ==="
if [ ! -f /swapfile ]; then
    sudo fallocate -l 4G /swapfile
    sudo chmod 600 /swapfile
    sudo mkswap /swapfile
    sudo swapon /swapfile
    echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab >/dev/null
    sudo sysctl -w vm.swappiness=10 >/dev/null
    echo 'vm.swappiness=10' | sudo tee -a /etc/sysctl.conf >/dev/null
fi

echo "=== 2. Installing Docker CE + Docker Compose plugin ==="
if ! command -v docker >/dev/null 2>&1; then
    sudo apt-get update -y
    sudo apt-get install -y ca-certificates curl git gnupg openssl
    sudo install -m 0755 -d /etc/apt/keyrings
    sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
    sudo chmod a+r /etc/apt/keyrings/docker.asc
    sudo tee /etc/apt/sources.list.d/docker.sources >/dev/null <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: $(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}")
Components: stable
Signed-By: /etc/apt/keyrings/docker.asc
EOF
    sudo apt-get update -y
    sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
    sudo usermod -aG docker "$USER"
    sudo systemctl enable --now docker
fi

echo "=== 3. Cloning or updating repository ==="
if [ ! -d "$APP_DIR" ]; then
    git clone "$REPO_URL" "$APP_DIR"
else
    git -C "$APP_DIR" pull
fi
cd "$APP_DIR"

echo "=== 4. Preparing agents/.env with generated secrets ==="
if [ ! -f agents/.env ]; then
    cp agents/.env.example agents/.env
    DB_PASS=$(openssl rand -base64 24 | tr -dc 'A-Za-z0-9' | head -c 24)
    ROOT_PASS=$(openssl rand -base64 28 | tr -dc 'A-Za-z0-9' | head -c 28)
    ROUTER_KEY="rtr_$(openssl rand -base64 32 | tr -dc 'A-Za-z0-9' | head -c 36)"
    GW_TOKEN=$(openssl rand -hex 32)

    sed -i "s|CHANGE_ME_STRONG_DB_PASSWORD|${DB_PASS}|g" agents/.env
    sed -i "s|CHANGE_ME_STRONG_MYSQL_ROOT_PASSWORD|${ROOT_PASS}|g" agents/.env
    sed -i "s|rtr_CHANGE_ME_RANDOM_SECRET|${ROUTER_KEY}|g" agents/.env
    sed -i "s|CHANGE_ME_RANDOM_HEX_TOKEN|${GW_TOKEN}|g" agents/.env
    chmod 600 agents/.env
    cp agents/.env .env
    chmod 600 .env

    echo ""
    echo ">>> Created agents/.env with generated DB and Router secrets."
    echo ">>> IMPORTANT: Edit agents/.env (and copy to .env) to set:"
    echo ">>>   DEEPSEEK_API_KEY, TELEGRAM_BOT_TOKEN, TELEGRAM_OWNER_ID"
    echo ">>> Then re-run ./deploy_pouta.sh"
    exit 0
fi

cp agents/.env .env
chmod 600 agents/.env .env

echo "=== 5. Ensuring non-root ownership on ChromaDB volume ==="
sudo docker volume create interactive-ai-tutor_chroma_data >/dev/null 2>&1 || true
sudo docker run --rm -v interactive-ai-tutor_chroma_data:/data python:3.11-slim chown -R 10001:10001 /data

echo "=== 6. Building and starting production stack (MySQL + MCP + Smart Router) ==="
sudo docker compose -f docker-compose.prod.yml up -d --build

echo "=== 7. Checking health ==="
sleep 5
sudo docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
curl -s http://127.0.0.1:8080/health && echo ""
echo "=== Deployment complete! Next: configure OpenClaw (see docs/SYSTEM_MANUAL.md Section 4). ==="
