#!/usr/bin/env bash
set -euo pipefail


if ! command -v jq >/dev/null 2>&1; then
  sudo apt-get update -y && sudo apt-get install -y jq
fi

DOMAIN="${INTERNAL_DOMAIN:-barmapol.pl}"

say(){ echo -e "\n[provision] $*"; }

say "Using internal domain: ${DOMAIN}"

say "Disabling systemd-resolved to free port 53"
if systemctl is-enabled systemd-resolved &>/dev/null || systemctl is-active systemd-resolved &>/dev/null; then
  sudo systemctl disable --now systemd-resolved || true
fi

echo -e "nameserver 1.1.1.1\nnameserver 8.8.8.8" | sudo tee /etc/resolv.conf >/dev/null

say "Starting docker compose (Traefik + Technitium + reszta usług)"
cd "/home/ubuntu/barmapol-migration"

docker compose pull
docker compose up -d

say "Provision finished OK"