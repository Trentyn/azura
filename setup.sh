#!/bin/bash
set -e

GREEN='\033[0;32m'
BLUE='\033[0;34m'
NC='\033[0m'

echo -e "${GREEN}=== Radio Server Setup ===${NC}"
echo ""

# ── Dependencies ──────────────────────────────────────────────────────────────

echo -e "${BLUE}[1/2] Dependencies${NC}"

if ! command -v curl &>/dev/null; then
    echo "Installing curl..."
    apt-get update -qq && apt-get install -y curl
fi

if ! command -v docker &>/dev/null; then
    echo "Installing Docker..."
    curl -fsSL https://get.docker.com | sh
fi

# ── AzuraCast ─────────────────────────────────────────────────────────────────

echo ""
echo -e "${BLUE}[2/2] AzuraCast${NC}"

curl -fsSL https://raw.githubusercontent.com/AzuraCast/AzuraCast/main/docker.sh > docker.sh
chmod +x docker.sh
bash docker.sh install

# ── Done ──────────────────────────────────────────────────────────────────────

echo ""
echo -e "${GREEN}=== Done! ===${NC}"
echo ""
echo "Next: run the CORS setup if your frontend is on a different domain:"
echo "  bash azuracast-cors-setup.sh"
