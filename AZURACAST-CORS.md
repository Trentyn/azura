# AzuraCast CORS Fix

## Problem

AzuraCast's PHP middleware adds `Access-Control-Allow-Origin` only to successful responses.
Error responses (500 — already queued / played recently, 429 — rate limited) are returned
without the header, causing browsers to block them with a CORS error.

## Why nginx-level fix is required

Setting `*` in AzuraCast Admin → System → Security covers 200 responses only.
For 500/429 the PHP exception handler doesn't run the CORS middleware — the header is missing.
The fix must be applied at the nginx level so it covers **all** response codes.

## Solution

Add a config file inside the AzuraCast container that:
1. Strips the PHP-added `Access-Control-Allow-Origin` header (prevents duplicates)
2. Adds a single correct header to **every** response via `always`

```nginx
# /etc/nginx/azuracast.conf.d/cors.conf
fastcgi_hide_header "Access-Control-Allow-Origin";
proxy_hide_header "Access-Control-Allow-Origin";
add_header "Access-Control-Allow-Origin" "https://your-frontend.com" always;
add_header "Access-Control-Allow-Methods" "GET, POST, OPTIONS" always;
add_header "Access-Control-Allow-Headers" "*" always;
```

This file is placed in `/etc/nginx/azuracast.conf.d/` which AzuraCast includes
**inside** the server block (bottom of `/etc/nginx/sites-available/default.vhost`):

```nginx
include /etc/nginx/azuracast.conf.d/*.conf;
```

`fastcgi_hide_header` removes what PHP sends; `proxy_hide_header` removes what Centrifugo
(SSE endpoint) sends. Without both, 200 responses get duplicate headers and browsers reject them.

## Automated setup

```bash
bash azuracast-cors-setup.sh
```

The script prompts for your frontend domain, writes the nginx config, saves a copy to the host,
and adds a `@reboot` cron job so the config survives container restarts.

## Manual steps

```bash
# 1. Write the config inside the container
docker exec azuracast bash -c '
mkdir -p /etc/nginx/azuracast.conf.d
cat > /etc/nginx/azuracast.conf.d/cors.conf << "EOF"
fastcgi_hide_header "Access-Control-Allow-Origin";
proxy_hide_header "Access-Control-Allow-Origin";
add_header "Access-Control-Allow-Origin" "https://your-frontend.com" always;
add_header "Access-Control-Allow-Methods" "GET, POST, OPTIONS" always;
add_header "Access-Control-Allow-Headers" "*" always;
EOF
nginx -s reload'

# 2. Save to host for persistence
mkdir -p /root/azuracast-nginx
docker cp azuracast:/etc/nginx/azuracast.conf.d/cors.conf /root/azuracast-nginx/cors.conf

# 3. Restore on reboot via cron
(crontab -l 2>/dev/null; echo "@reboot sleep 30 && docker cp /root/azuracast-nginx/cors.conf azuracast:/etc/nginx/azuracast.conf.d/cors.conf && docker exec azuracast nginx -s reload") | crontab -
```

## Verification

```bash
curl -I -X POST \
  -H "Origin: https://your-frontend.com" \
  https://your-azuracast-domain/api/station/1/request/nonexistent 2>&1 \
  | grep -i "access-control"
```

Expected output (even on 500):
```
access-control-allow-origin: https://your-frontend.com
access-control-allow-methods: GET, POST, OPTIONS
access-control-allow-headers: *
```

## Key files

| Path | Description |
|------|-------------|
| `/etc/nginx/azuracast.conf.d/cors.conf` | Active nginx config (inside container, lost on recreate) |
| `/root/azuracast-nginx/cors.conf` | Host copy (persistent) |
| `crontab -l` | `@reboot` entry that restores the config |
