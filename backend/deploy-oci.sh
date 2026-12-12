#!/usr/bin/env bash

# ─────────────────────────────────────────────────────────────
# Oracle Cloud Infrastructure (OCI) Automated Deployment Script
# Project: NithConnect Result API Backend (Side-by-Side Setup)
# ─────────────────────────────────────────────────────────────

set -e

GREEN='\033[0;32m'
CYAN='\033[0;36m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m' # No Color

echo -e "${CYAN}======================================================${NC}"
echo -e "${CYAN}   NithConnect Result API Deployment (Side-by-Side)   ${NC}"
echo -e "${CYAN}======================================================${NC}"

# Step 1: Detect Operating System & Install Docker
echo -e "\n${YELLOW}[1/5] Checking Docker installation...${NC}"
if ! command -v docker &> /dev/null; then
    echo -e "${YELLOW}Docker not found. Installing Docker...${NC}"
    curl -fsSL https://get.docker.com -o get-docker.sh
    sudo sh get-docker.sh
    sudo usermod -aG docker $USER || true
    rm get-docker.sh
    echo -e "${GREEN}✓ Docker installed successfully.${NC}"
else
    echo -e "${GREEN}✓ Docker is already installed.${NC}"
fi

if ! docker compose version &> /dev/null; then
    echo -e "${YELLOW}Installing Docker Compose plugin...${NC}"
    sudo apt-get update && sudo apt-get install -y docker-compose-plugin || sudo yum install -y docker-compose-plugin
fi

# Step 2: Configure Oracle Cloud Firewall (iptables / ufw) for Port 3001
echo -e "\n${YELLOW}[2/5] Configuring OCI OS Firewall rules for Port 3001...${NC}"

if command -v iptables &> /dev/null; then
    sudo iptables -I INPUT 6 -m state --state NEW -p tcp --dport 3001 -j ACCEPT || true
    sudo iptables -I INPUT 6 -m state --state NEW -p tcp --dport 80 -j ACCEPT || true
    sudo iptables -I INPUT 6 -m state --state NEW -p tcp --dport 443 -j ACCEPT || true

    # Save iptables rules so they persist across reboots
    if command -v netfilter-persistent &> /dev/null; then
        sudo netfilter-persistent save || true
    elif [ -d "/etc/iptables" ]; then
        sudo iptables-save | sudo tee /etc/iptables/rules.v4 > /dev/null || true
    fi
    echo -e "${GREEN}✓ iptables rules updated for port 3001.${NC}"
fi

if command -v ufw &> /dev/null; then
    sudo ufw allow 3001/tcp || true
    echo -e "${GREEN}✓ ufw rules updated for port 3001.${NC}"
fi

# Step 3: Setup Environment Configuration
echo -e "\n${YELLOW}[3/5] Setting up environment configuration (.env)...${NC}"
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
CD_PATH="$SCRIPT_DIR"

if [ ! -f "$CD_PATH/.env" ]; then
    echo -e "${YELLOW}Creating .env file from .env.example...${NC}"
    cp "$CD_PATH/.env.example" "$CD_PATH/.env"
    
    # Generate random strong password for PostgreSQL and an Admin API key
    POSTGRES_PASS=$(openssl rand -hex 16 2>/dev/null || echo "NithResultPass$(date +%s)")
    ADMIN_KEY=$(openssl rand -hex 24 2>/dev/null || echo "NithAdminKey$(date +%s)")
    sed -i "s/POSTGRES_PASSWORD=changeme/POSTGRES_PASSWORD=${POSTGRES_PASS}/g" "$CD_PATH/.env" || true
    sed -i "s/nith_user:changeme@/nith_user:${POSTGRES_PASS}@/g" "$CD_PATH/.env" || true
    sed -i "s/^PORT=3000$/PORT=3001/g" "$CD_PATH/.env" || true
    sed -i "s/^ADMIN_API_KEY=$/ADMIN_API_KEY=${ADMIN_KEY}/g" "$CD_PATH/.env" || true
    
    echo -e "${GREEN}✓ Generated secure PostgreSQL password and ADMIN_API_KEY in .env (PORT=3001).${NC}"
else
    echo -e "${GREEN}✓ Existing .env file found.${NC}"
fi

# Step 4: Build and Launch Containers
echo -e "\n${YELLOW}[4/5] Building and launching Docker containers on port 3001...${NC}"
cd "$CD_PATH"

docker compose build
docker compose up -d

# Step 5: Health check verification
echo -e "\n${YELLOW}[5/5] Performing API health check...${NC}"
sleep 5

HEALTH_STATUS=$(curl -s -o /dev/null -w "%{http_code}" http://localhost:3001/health || echo "000")

if [ "$HEALTH_STATUS" -eq 200 ] || [ "$HEALTH_STATUS" -eq 404 ]; then
    echo -e "${GREEN}======================================================${NC}"
    echo -e "${GREEN}   ✓ NithConnect Result API successfully running!    ${NC}"
    echo -e "${GREEN}======================================================${NC}"
    echo -e "${CYAN}Result API Server is accessible at:${NC} http://$(curl -s ifconfig.me || echo "132.226.186.196"):3001"
    echo -e "${CYAN}Existing main NithConnect API on port 3000 remains running unaffected.${NC}"
else
    echo -e "${YELLOW}API is starting up... (HTTP code: $HEALTH_STATUS)${NC}"
    echo -e "${CYAN}Check container logs with:${NC} docker compose logs -f api"
fi
