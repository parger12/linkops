#!/usr/bin/env bash
# Install or update linkops on an Ubuntu VM (e.g. an Oracle Cloud instance).
# Run on the server:  curl -fsSL <raw url of this file> | bash   or   bash deploy/oracle/install.sh
#   PUBLIC_URL  base URL for short links (default: http://<public ip>)
#   HTTP_PORT   port the API is published on (default: 80)
#   REPO / REF  git source (default: github.com/parger12/linkops, branch main)
set -euo pipefail

REPO="${REPO:-https://github.com/parger12/linkops.git}"
REF="${REF:-main}"
DIR=/opt/linkops
HTTP_PORT="${HTTP_PORT:-80}"

log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }

if ! command -v docker >/dev/null 2>&1; then
  # Docker's apt repo directly: get.docker.com also pulls packages that don't exist for older releases.
  log "installing Docker"
  . /etc/os-release
  sudo install -m 0755 -d /etc/apt/keyrings
  sudo curl -fsSL "https://download.docker.com/linux/ubuntu/gpg" -o /etc/apt/keyrings/docker.asc
  sudo chmod a+r /etc/apt/keyrings/docker.asc
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc]" \
       "https://download.docker.com/linux/ubuntu $VERSION_CODENAME stable" |
    sudo tee /etc/apt/sources.list.d/docker.list >/dev/null
  sudo apt-get -qq update
  sudo DEBIAN_FRONTEND=noninteractive apt-get -y -qq install \
    docker-ce docker-ce-cli containerd.io docker-compose-plugin docker-buildx-plugin >/dev/null
fi
sudo systemctl enable --now docker
sudo apt-get install -y -qq git python3 >/dev/null

log "fetching $REPO ($REF) into $DIR"
if [[ -d "$DIR/.git" ]]; then
  sudo git -C "$DIR" fetch -q origin "$REF"
  sudo git -C "$DIR" checkout -q -B "$REF" FETCH_HEAD
else
  sudo git clone -q --branch "$REF" "$REPO" "$DIR"
fi

if [[ ! -f "$DIR/.env" ]]; then
  ip="$(curl -fsS -m 5 https://ifconfig.me || hostname -I | awk '{print $1}')"
  url="${PUBLIC_URL:-http://$ip}"
  [[ "$HTTP_PORT" != 80 && -z "${PUBLIC_URL:-}" ]] && url="$url:$HTTP_PORT"
  log "writing $DIR/.env (BASE_URL=$url)"
  sudo tee "$DIR/.env" >/dev/null <<ENV
BASE_URL=$url
API_PORT=$HTTP_PORT
WORKER_METRICS_PORT=127.0.0.1:9100
POSTGRES_PASSWORD=$(openssl rand -hex 16)
ENV
  sudo chmod 600 "$DIR/.env"
fi

# Oracle's Ubuntu images ship iptables rules that reject everything except SSH.
if sudo iptables -C INPUT -p tcp --dport "$HTTP_PORT" -j ACCEPT 2>/dev/null; then
  :
else
  log "opening tcp/$HTTP_PORT in iptables"
  sudo iptables -I INPUT 1 -p tcp -m state --state NEW --dport "$HTTP_PORT" -j ACCEPT
  if command -v netfilter-persistent >/dev/null 2>&1; then sudo netfilter-persistent save >/dev/null; fi
fi

log "installing systemd unit"
sudo install -m 644 "$DIR/deploy/oracle/linkops.service" /etc/systemd/system/linkops.service
sudo systemctl daemon-reload
sudo systemctl enable linkops.service >/dev/null
sudo systemctl restart linkops.service

log "smoke test"
"$DIR/scripts/smoke-test.sh" "http://127.0.0.1:$HTTP_PORT"
log "done: $(sudo grep ^BASE_URL "$DIR/.env" | cut -d= -f2)"
