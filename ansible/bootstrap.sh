#!/usr/bin/env bash
# Rebuild the on-prem Ubuntu VM from this repo: install Ansible, then apply the playbook twice
# (the second run must report changed=0). Run it on the Ubuntu VM after cloning the repo:
#   sudo apt update && sudo apt install -y git
#   git clone https://github.com/eliorhaziza-cmyk/hybrid-lab.git
#   bash hybrid-lab/ansible/bootstrap.sh
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"

if ! command -v apt-get >/dev/null; then
  echo "This script supports Ubuntu/Debian only." >&2
  exit 1
fi

echo "==> Installing ansible and git (sudo password needed)"
sudo apt-get update
sudo apt-get install -y ansible git

echo "==> Connectivity check"
ansible onprem -m ping

echo "==> Applying the playbook (enter the sudo password when asked)"
ansible-playbook playbooks/site.yml -K

echo "==> Second run: expect changed=0"
ansible-playbook playbooks/site.yml -K

echo "==> Result"
curl -s http://localhost || true
systemctl is-active nginx chrony
