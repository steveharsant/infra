#!/usr/bin/env bash
#
# Installs the CrowdSec firewall bouncer on the Docker host and connects it to
# the crowdsec container's LAPI on 127.0.0.1:8085.
#
# The bouncer adds its rules to the DOCKER-USER chain as well as INPUT.
# Docker-published ports skip the INPUT chain, so without DOCKER-USER the
# bouncer would not block traffic to NPM or any other container.
#
# Usage: sudo ./install_crowdsec_firewall_bouncer.sh <bouncer_api_key>
# The key must match CROWDSEC_BOUNCER_KEY in hosts/file/.env.

set -euo pipefail

api_key=${1:-}
config=/etc/crowdsec/bouncers/crowdsec-firewall-bouncer.yaml

if [[ -z "$api_key" ]]; then
  echo 'Usage: install_crowdsec_firewall_bouncer.sh <bouncer_api_key>' >&2
  exit 1
fi

if [[ $EUID -ne 0 ]]; then
  echo 'Run this script as root' >&2
  exit 1
fi

# Adds the official CrowdSec apt repository, unless it is already set up.
# On hosts where the installer cannot install gpg (for example Debian 11 after
# its security archive was frozen), add the repository by hand first.
if [[ ! -f /etc/apt/sources.list.d/crowdsec_crowdsec.list ]]; then
  curl -fsSL https://install.crowdsec.net | sh
fi
apt-get update -o Dir::Etc::sourcelist=sources.list.d/crowdsec_crowdsec.list \
  -o Dir::Etc::sourceparts=- -o APT::Get::List-Cleanup=0
apt-get install -y crowdsec-firewall-bouncer-iptables

sed -i \
  -e "s|^api_url:.*|api_url: http://127.0.0.1:8085/|" \
  -e "s|^api_key:.*|api_key: ${api_key}|" \
  -e "s|^#\? *- DOCKER-USER|  - DOCKER-USER|" \
  "$config"

if ! grep -q '^  - DOCKER-USER' "$config"; then
  echo "DOCKER-USER chain not set in $config. Add it under iptables_chains." >&2
  exit 1
fi

# At boot, start the bouncer only after Docker has created the DOCKER-USER
# chain and the crowdsec container's LAPI answers. The two waits run before
# the package's own config test, so ExecStartPre is reset and re-added.
mkdir -p /etc/systemd/system/crowdsec-firewall-bouncer.service.d
cat > /etc/systemd/system/crowdsec-firewall-bouncer.service.d/10-wait-for-docker.conf <<'EOF'
[Unit]
After=docker.service
Wants=docker.service

[Service]
ExecStartPre=
ExecStartPre=/bin/sh -c 'until /usr/sbin/iptables -n -L DOCKER-USER >/dev/null 2>&1; do sleep 2; done'
ExecStartPre=/bin/sh -c 'until /usr/bin/curl -fs -o /dev/null http://127.0.0.1:8085/health; do sleep 2; done'
ExecStartPre=/usr/bin/crowdsec-firewall-bouncer -c /etc/crowdsec/bouncers/crowdsec-firewall-bouncer.yaml -t
TimeoutStartSec=300
EOF

systemctl daemon-reload
systemctl enable crowdsec-firewall-bouncer
systemctl restart crowdsec-firewall-bouncer
systemctl --no-pager status crowdsec-firewall-bouncer
