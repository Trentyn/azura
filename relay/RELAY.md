# AzuraCast Relay Setup

## Problem

Running AzuraCast at home exposes your home IP address to the public internet.
Cloudflare cannot be used to proxy audio streams (ToS violation).
A cheap VPS relay hides your home IP while keeping the stream fully functional.

## Architecture

```
Listener → fm.yourdomain.com → VPS relay (nginx) → home IP/DDNS:443 → AzuraCast
```

The VPS:
- Terminates TLS with a Let's Encrypt certificate
- Proxies all traffic to your home AzuraCast
- Hides your home IP from the public internet

## Requirements

- A VPS with a public IP (1 vCPU, 512 MB RAM is enough)
- A domain/subdomain pointing to the VPS IP
- AzuraCast running at home on port 443 (or any port)
- A DDNS hostname for your home IP (recommended, so the relay config survives IP changes)

## Automated setup

```bash
bash relay-setup.sh
```

The script prompts for:
- Public relay domain (e.g. `fm.example.com`)
- Upstream host (home IP or DDNS hostname)
- Upstream port (default: 443)
- Whether to verify upstream SSL
- Let's Encrypt email

It then installs nginx, writes a temporary HTTP config for certbot, obtains a certificate, rewrites a final unified HTTP/HTTPS relay config, and saves everything to `/root/relay-config/`.

The final config includes dedicated locations for AzuraCast realtime metadata:
- `/api/live/nowplaying/sse` with proxy buffering disabled for Server-Sent Events.
- `/api/live/nowplaying/websocket` with upgrade headers for websocket clients.

The script also removes the default nginx site and any previous generic `relay` enabled site to avoid duplicate `server_name` blocks for the relay domain.

## Manual steps

```bash
# 1. Install dependencies
apt update && apt install -y nginx certbot python3-certbot-nginx

# 2. Write nginx config
cat > /etc/nginx/sites-available/fm.example.com << 'EOF'
server {
    listen 80;
    server_name fm.example.com;

    location / {
        proxy_pass https://home.example.com:443;
        proxy_set_header Host fm.example.com;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_ssl_verify off;
        proxy_http_version 1.1;
        proxy_set_header Connection "";
        proxy_buffering off;
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
    }
}
EOF

ln -s /etc/nginx/sites-available/fm.example.com /etc/nginx/sites-enabled/
nginx -t && systemctl reload nginx

# 3. Obtain certificate (DNS must already point to this VPS)
certbot --nginx -d fm.example.com
```

## Home firewall

After the relay is working, restrict your home firewall to only accept port 443 from the VPS IP.
This prevents anyone from bypassing the relay and connecting to your home IP directly.

```
Allow  TCP 443 from <VPS_IP>
Deny   TCP 443 from any
```

## Verification

```bash
curl -I https://fm.example.com/api/nowplaying/1
# Expected: HTTP/2 200
```

Verify the AzuraCast SSE feed:

```bash
curl -i -N --http1.1 --max-time 30 \
  -H 'Accept: text/event-stream' \
  'https://fm.example.com/api/live/nowplaying/sse?cf_connect=%7B%22subs%22%3A%7B%22station%3Ayour_station_shortcode%22%3A%7B%22recover%22%3Atrue%7D%7D%7D'
# Expected: HTTP 200, Content-Type: text/event-stream, and data: ... events.
```

## Persistence

- nginx config: `/etc/nginx/sites-available/<domain>`
- Certbot auto-renewal: already configured by the installer (`/etc/cron.d/certbot`)
- Saved copy: `/root/relay-config/nginx.conf` and `/root/relay-config/relay.env`

## Bandwidth estimate

| Listeners (24/7) | Bitrate   | Monthly traffic |
|------------------|-----------|-----------------|
| 10               | 128 kbps  | ~400 GB         |
| 20               | 128 kbps  | ~800 GB         |
| 50               | 128 kbps  | ~2 TB           |

Choose a VPS with sufficient monthly bandwidth. Hetzner CAX11 (€3.29/mo) includes 20 TB.
