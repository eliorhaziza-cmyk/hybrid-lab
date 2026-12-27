# Stage 4: Ansible

Configures the on-prem Ubuntu VM by playbook: a baseline role (packages, timezone, time sync, MOTD)
and a web role (nginx with a templated landing page). The Ubuntu VM is the control node and the first
managed host (local connection).

## Run it (on the Ubuntu VM)
```bash
sudo apt update && sudo apt install -y ansible git
git clone https://github.com/eliorhaziza-cmyk/hybrid-lab.git
cd hybrid-lab/ansible

ansible all -m ping                                   # connectivity check
ansible-playbook playbooks/site.yml --check --diff -K  # dry run, shows what would change
ansible-playbook playbooks/site.yml -K                 # apply (-K asks for the sudo password)
ansible-playbook playbooks/site.yml -K                 # again: should report changed=0 (idempotent)
curl http://localhost                                  # landing page
```

## Recover the Ubuntu VM
After losing the VM (for example a deleted snapshot), reinstall Ubuntu Server (hostname `ubuntu-lan1`, NIC on VMnet2, address 10.10.1.100), then:
```bash
sudo apt update && sudo apt install -y git
git clone https://github.com/eliorhaziza-cmyk/hybrid-lab.git
bash hybrid-lab/ansible/bootstrap.sh
```
The script installs Ansible, checks connectivity, applies the playbook and runs it a second time (expect `changed=0`).
Restored: baseline packages, timezone, chrony, MOTD, nginx and the landing page.
Not restored: personal files, `~/.ssh` keys (back up the EC2 private key separately), and anything configured by hand that is not in a role.

## Layout
```
ansible/
  ansible.cfg
  inventory.ini
  bootstrap.sh         one-command recovery (install Ansible, apply, re-apply)
  playbooks/site.yml
  roles/
    baseline/  (defaults, tasks)
    web/       (tasks, handlers, templates)
```

## Ideas to extend
- Add a second VM to `[onprem]` and run the same playbook against both.
- Manage the AWS test EC2 over the VPN (Amazon Linux uses dnf, so add OS-family conditionals).
- Add `ansible-lint` and a `--check` run to CI.
