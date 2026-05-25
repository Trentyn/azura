#!/bin/bash
set -e

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

echo -e "${BLUE}=== AzuraCast CORS Setup ===${NC}"
echo ""
echo "Adds CORS headers to AzuraCast nginx so your frontend can access the API"
echo "(including error responses 500/429 that AzuraCast PHP doesn't cover)."
echo ""

# ── Get allowed origin ────────────────────────────────────────────────────────

read -p "Your frontend domain (e.g. sanwerauze.com): " RAW_DOMAIN

# Strip any existing protocol prefix
RAW_DOMAIN="${RAW_DOMAIN#https://}"
RAW_DOMAIN="${RAW_DOMAIN#http://}"
RAW_DOMAIN="${RAW_DOMAIN%/}"

read -p "Does your site use HTTPS? [Y/n] " USE_HTTPS
if [[ "$USE_HTTPS" =~ ^[Nn]$ ]]; then
  ORIGIN="http://${RAW_DOMAIN}"
else
  ORIGIN="https://${RAW_DOMAIN}"
fi

echo ""
echo -e "${YELLOW}Will allow CORS from: ${ORIGIN}${NC}"
read -p "Continue? [Y/n] " CONFIRM
[[ "$CONFIRM" =~ ^[Nn]$ ]] && { echo "Aborted."; exit 1; }

# ── Container name ────────────────────────────────────────────────────────────

CONTAINER="${AZURACAST_CONTAINER:-azuracast}"

if ! docker inspect "$CONTAINER" &>/dev/null; then
  echo ""
  echo -e "${YELLOW}Container '$CONTAINER' not found.${NC}"
  read -p "AzuraCast container name: " CONTAINER
  if ! docker inspect "$CONTAINER" &>/dev/null; then
    echo "Error: container '$CONTAINER' does not exist."
    exit 1
  fi
fi

# ── Write cors.conf inside the container ─────────────────────────────────────

echo ""
echo -e "${BLUE}[1/3] Writing nginx CORS config inside container...${NC}"

docker exec "$CONTAINER" bash -c "
mkdir -p /etc/nginx/azuracast.conf.d
cat > /etc/nginx/azuracast.conf.d/cors.conf << 'NGINXEOF'
fastcgi_hide_header \"Access-Control-Allow-Origin\";
proxy_hide_header \"Access-Control-Allow-Origin\";
add_header \"Access-Control-Allow-Origin\" \"${ORIGIN}\" always;
add_header \"Access-Control-Allow-Methods\" \"GET, POST, OPTIONS\" always;
add_header \"Access-Control-Allow-Headers\" \"*\" always;
NGINXEOF
"

docker exec "$CONTAINER" nginx -s reload
echo -e "${GREEN}nginx reloaded.${NC}"

# ── Persist on host ───────────────────────────────────────────────────────────

echo ""
echo -e "${BLUE}[2/3] Saving cors.conf to host for persistence...${NC}"

mkdir -p /root/azuracast-nginx
docker cp "${CONTAINER}:/etc/nginx/azuracast.conf.d/cors.conf" /root/azuracast-nginx/cors.conf
echo -e "${GREEN}Saved to /root/azuracast-nginx/cors.conf${NC}"

# ── Cron job ──────────────────────────────────────────────────────────────────

echo ""
echo -e "${BLUE}[3/3] Adding @reboot cron job...${NC}"

CRON_LINE="@reboot sleep 30 && docker cp /root/azuracast-nginx/cors.conf ${CONTAINER}:/etc/nginx/azuracast.conf.d/cors.conf && docker exec ${CONTAINER} nginx -s reload"

if crontab -l 2>/dev/null | grep -qF "azuracast-nginx/cors.conf"; then
  echo "Cron job already exists, skipping."
else
  (crontab -l 2>/dev/null; echo "$CRON_LINE") | crontab -
  echo -e "${GREEN}Cron job added.${NC}"
fi

# ── Done ──────────────────────────────────────────────────────────────────────

echo ""
echo -e "${GREEN}=== Done! ===${NC}"
echo ""
echo "CORS is now configured for: ${ORIGIN}"
echo ""
echo "What was set up:"
echo "  - /etc/nginx/azuracast.conf.d/cors.conf inside the container"
echo "  - /root/azuracast-nginx/cors.conf on the host (survives container recreate)"
echo "  - @reboot cron job that restores the config after server restart"
echo ""
echo "Verify with:"
echo "  curl -I -X POST -H 'Origin: ${ORIGIN}' https://<your-azuracast-domain>/api/station/1/request/test 2>&1 | grep -i 'access-control'"
