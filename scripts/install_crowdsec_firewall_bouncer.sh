#!/usr/bin/env bash
#
# Installs the CrowdSec firewall bouncer on the Docker host and connects it to
# the crowdsec container's LAPI on 127.0.0.1:8080.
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

# Adds the official CrowdSec apt repository.
curl -fsSL https://install.crowdsec.net | sh
apt-get install -y crowdsec-firewall-bouncer-iptables

sed -i \
  -e "s|^api_url:.*|api_url: http://127.0.0.1:8080/|" \
  -e "s|^api_key:.*|api_key: ${api_key}|" \
  -e "s|^#\? *- DOCKER-USER|  - DOCKER-USER|" \
  "$config"

if ! grep -q '^  - DOCKER-USER' "$config"; then
  echo "DOCKER-USER chain not set in $config. Add it under iptables_chains." >&2
  exit 1
fi

systemctl enable crowdsec-firewall-bouncer
systemctl restart crowdsec-firewall-bouncer
systemctl --no-pager status crowdsec-firewall-bouncer
