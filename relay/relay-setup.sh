#!/bin/bash
set -e

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
RED='\033[0;31m'
NC='\033[0m'

echo -e "${BLUE}=== AzuraCast Relay Setup ===${NC}"
echo ""
echo "Sets up an nginx reverse proxy on this VPS to relay your AzuraCast stream,"
echo "hiding your home IP behind a VPS and obtaining a Let's Encrypt certificate."
echo ""

# ── Relay domain ──────────────────────────────────────────────────────────────

read -p "Public domain for this relay (e.g. fm.example.com): " RELAY_DOMAIN
RELAY_DOMAIN="${RELAY_DOMAIN#https://}"
RELAY_DOMAIN="${RELAY_DOMAIN#http://}"
RELAY_DOMAIN="${RELAY_DOMAIN%/}"

if [[ -z "$RELAY_DOMAIN" ]]; then
  echo -e "${RED}Error: domain cannot be empty.${NC}"
  exit 1
fi

# ── Upstream ──────────────────────────────────────────────────────────────────

read -p "Upstream host (home IP or DDNS domain, e.g. home.example.com): " UPSTREAM_HOST
UPSTREAM_HOST="${UPSTREAM_HOST#https://}"
UPSTREAM_HOST="${UPSTREAM_HOST#http://}"
UPSTREAM_HOST="${UPSTREAM_HOST%/}"

if [[ -z "$UPSTREAM_HOST" ]]; then
  echo -e "${RED}Error: upstream host cannot be empty.${NC}"
  exit 1
fi

read -p "Upstream port [443]: " UPSTREAM_PORT
UPSTREAM_PORT="${UPSTREAM_PORT:-443}"

if [[ "$UPSTREAM_PORT" == "443" || "$UPSTREAM_PORT" == "8443" ]]; then
  UPSTREAM_SCHEME="https"
else
  UPSTREAM_SCHEME="http"
fi

read -p "Verify upstream SSL certificate? [y/N]: " VERIFY_SSL
if [[ "$VERIFY_SSL" =~ ^[Yy]$ ]]; then
  SSL_VERIFY="on"
  SSL_TRUSTED_CERT="        proxy_ssl_trusted_certificate /etc/ssl/certs/ca-certificates.crt;"
else
  SSL_VERIFY="off"
  SSL_TRUSTED_CERT=""
fi

read -p "Email for Let's Encrypt notifications: " LE_EMAIL
if [[ -z "$LE_EMAIL" ]]; then
  echo -e "${RED}Error: email cannot be empty.${NC}"
  exit 1
fi

echo ""
echo -e "${YELLOW}Relay domain : ${RELAY_DOMAIN}${NC}"
echo -e "${YELLOW}Upstream     : ${UPSTREAM_SCHEME}://${UPSTREAM_HOST}:${UPSTREAM_PORT}${NC}"
echo -e "${YELLOW}SSL verify   : ${SSL_VERIFY}${NC}"
echo -e "${YELLOW}LE email     : ${LE_EMAIL}${NC}"
echo ""
read -p "Continue? [Y/n] " CONFIRM
[[ "$CONFIRM" =~ ^[Nn]$ ]] && { echo "Aborted."; exit 1; }

# ── Install dependencies ──────────────────────────────────────────────────────

echo ""
echo -e "${BLUE}[1/5] Installing nginx and certbot...${NC}"

apt-get update -qq
apt-get install -y -qq nginx certbot python3-certbot-nginx dnsutils

systemctl enable nginx
echo -e "${GREEN}nginx enabled on boot.${NC}"

# ── Firewall ──────────────────────────────────────────────────────────────────

echo ""
echo -e "${BLUE}[2/5] Checking firewall...${NC}"

if command -v ufw &>/dev/null && ufw status | grep -q "Status: active"; then
  ufw allow 80/tcp
  ufw allow 443/tcp
  echo -e "${GREEN}UFW: opened ports 80 and 443.${NC}"
else
  echo -e "${YELLOW}UFW is inactive — firewall is open, skipping.${NC}"
fi

# ── DNS check ─────────────────────────────────────────────────────────────────

echo ""
echo -e "${BLUE}[3/5] Checking DNS for ${RELAY_DOMAIN}...${NC}"

VPS_IP=$(curl -s https://api.ipify.org)
RESOLVED_IP=$(dig +short "$RELAY_DOMAIN" | tail -n1)

if [[ "$RESOLVED_IP" != "$VPS_IP" ]]; then
  echo -e "${YELLOW}Warning: ${RELAY_DOMAIN} resolves to ${RESOLVED_IP:-<nothing>} but this server's IP is ${VPS_IP}.${NC}"
  echo -e "${YELLOW}Certbot will fail if DNS is not pointing here. Make sure DNS is correct before continuing.${NC}"
  read -p "Continue anyway? [y/N] " DNS_CONFIRM
  [[ ! "$DNS_CONFIRM" =~ ^[Yy]$ ]] && { echo "Aborted."; exit 1; }
else
  echo -e "${GREEN}DNS OK: ${RELAY_DOMAIN} → ${VPS_IP}${NC}"
fi

# ── Nginx config helpers ──────────────────────────────────────────────────────

write_http_config() {
  cat > "$CONF_PATH" << NGINXEOF
server {
    listen 80;
    server_name ${RELAY_DOMAIN};

    location / {
        resolver 1.1.1.1 valid=30s;
        proxy_pass ${UPSTREAM_SCHEME}://${UPSTREAM_HOST}:${UPSTREAM_PORT};
        proxy_set_header Host \$host;
        proxy_set_header X-Forwarded-Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_ssl_server_name on;
        proxy_ssl_verify ${SSL_VERIFY};
${SSL_TRUSTED_CERT}
    }
}
NGINXEOF
}

write_https_config() {
  cat > "$CONF_PATH" << NGINXEOF
map \$http_upgrade \$connection_upgrade {
    default upgrade;
    ''      close;
}

server {
    listen 80;
    server_name ${RELAY_DOMAIN};
    return 301 https://\$host\$request_uri;
}

server {
    listen 443 ssl;
    server_name ${RELAY_DOMAIN};

    ssl_certificate /etc/letsencrypt/live/${RELAY_DOMAIN}/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/${RELAY_DOMAIN}/privkey.pem;
    include /etc/letsencrypt/options-ssl-nginx.conf;
    ssl_dhparam /etc/letsencrypt/ssl-dhparams.pem;

    location /api/live/nowplaying/websocket {
        resolver 1.1.1.1 valid=30s;
        proxy_pass ${UPSTREAM_SCHEME}://${UPSTREAM_HOST}:${UPSTREAM_PORT};
        proxy_set_header Host \$host;
        proxy_set_header X-Forwarded-Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_ssl_server_name on;
        proxy_ssl_verify ${SSL_VERIFY};
${SSL_TRUSTED_CERT}
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection \$connection_upgrade;
        proxy_buffering off;
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
    }

    location /api/live/nowplaying/sse {
        resolver 1.1.1.1 valid=30s;
        proxy_pass ${UPSTREAM_SCHEME}://${UPSTREAM_HOST}:${UPSTREAM_PORT};
        proxy_set_header Host \$host;
        proxy_set_header X-Forwarded-Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_set_header Connection "";
        proxy_set_header Accept-Encoding "";
        proxy_ssl_server_name on;
        proxy_ssl_verify ${SSL_VERIFY};
${SSL_TRUSTED_CERT}
        proxy_http_version 1.1;
        proxy_buffering off;
        proxy_cache off;
        gzip off;
        add_header X-Accel-Buffering no always;
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
    }

    location / {
        resolver 1.1.1.1 valid=30s;
        proxy_pass ${UPSTREAM_SCHEME}://${UPSTREAM_HOST}:${UPSTREAM_PORT};
        proxy_set_header Host \$host;
        proxy_set_header X-Forwarded-Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_ssl_server_name on;
        proxy_ssl_verify ${SSL_VERIFY};
${SSL_TRUSTED_CERT}
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection \$connection_upgrade;
        proxy_buffering off;
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
    }
}
NGINXEOF
}

# ── Write initial HTTP-only nginx config ──────────────────────────────────────

echo ""
echo -e "${BLUE}[4/5] Writing nginx config...${NC}"

# Remove default and previous generic relay sites to avoid server_name conflicts.
rm -f /etc/nginx/sites-enabled/default
rm -f /etc/nginx/sites-enabled/relay

CONF_PATH="/etc/nginx/sites-available/${RELAY_DOMAIN}"

write_http_config
ln -sf "$CONF_PATH" "/etc/nginx/sites-enabled/${RELAY_DOMAIN}"

nginx -t
systemctl reload nginx
echo -e "${GREEN}nginx loaded.${NC}"

# ── Obtain SSL certificate ────────────────────────────────────────────────────

echo ""
echo -e "${BLUE}[5/5] Obtaining Let's Encrypt certificate...${NC}"

certbot --nginx -d "$RELAY_DOMAIN" --non-interactive --agree-tos -m "$LE_EMAIL"

echo -e "${BLUE}Writing final HTTPS relay config...${NC}"
write_https_config
nginx -t
systemctl reload nginx
echo -e "${GREEN}Certificate obtained and nginx reloaded.${NC}"

# ── Save config ───────────────────────────────────────────────────────────────

mkdir -p /root/relay-config
cp "$CONF_PATH" /root/relay-config/nginx.conf
cat > /root/relay-config/relay.env << ENVEOF
RELAY_DOMAIN=${RELAY_DOMAIN}
UPSTREAM_HOST=${UPSTREAM_HOST}
UPSTREAM_PORT=${UPSTREAM_PORT}
UPSTREAM_SCHEME=${UPSTREAM_SCHEME}
ENVEOF

# ── Done ──────────────────────────────────────────────────────────────────────

echo ""
echo -e "${GREEN}=== Done! ===${NC}"
echo ""
echo "Relay is live at: https://${RELAY_DOMAIN}"
echo "Forwarding to   : ${UPSTREAM_SCHEME}://${UPSTREAM_HOST}:${UPSTREAM_PORT}"
echo ""
echo "Next steps:"
echo "  - Home firewall: restrict port ${UPSTREAM_PORT} to this VPS IP (${VPS_IP}) only"
echo "  - Certbot auto-renewal is already configured by the installer"
echo ""
echo "Verify:"
echo "  curl -I https://${RELAY_DOMAIN}/api/nowplaying/1"
