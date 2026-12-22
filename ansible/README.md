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

## Layout
```
ansible/
  ansible.cfg
  inventory.ini
  playbooks/site.yml
  roles/
    baseline/  (defaults, tasks)
    web/       (tasks, handlers, templates)
```

## Ideas to extend
- Add a second VM to `[onprem]` and run the same playbook against both.
- Manage the AWS test EC2 over the VPN (Amazon Linux uses dnf, so add OS-family conditionals).
- Add `ansible-lint` and a `--check` run to CI.
