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

## Manage the AWS EC2 instance (over the VPN)
The same Ubuntu VM also configures the test EC2 instance (Amazon Linux 2023) through the tunnel, with its own playbook `playbooks/aws.yml` and the `[aws]` inventory group (`ec2-user`, SSH key pair `hybrid-lab`, address `10.20.1.50` pinned by Terraform). It is separate from `site.yml` so that recovering the on-prem VM does not depend on AWS being up.

The VPC has no NAT, so the EC2 roles install no packages: `ec2_baseline` sets the timezone, keeps chrony running and writes the MOTD; `ec2_web` keeps the test page, the `lab-web` systemd unit and the service in the desired state.
```bash
cd ~/hybrid-lab/ansible
ansible aws -m ping                                  # SSH over the VPN works (first time: type yes, or it is accepted automatically)
ansible-playbook playbooks/aws.yml --check --diff    # dry run
ansible-playbook playbooks/aws.yml                   # apply (no -K needed: ec2-user has passwordless sudo)
ansible-playbook playbooks/aws.yml                   # again: changed=0
curl http://10.20.1.50/
```
After `terraform destroy` and `apply` the host key changes: run `ssh-keygen -R 10.20.1.50` first.

## Layout
```
ansible/
  ansible.cfg
  inventory.ini        [onprem] ubuntu-lan1 (local), [aws] lab-ec2 (SSH over the VPN)
  bootstrap.sh         one-command recovery (install Ansible, apply, re-apply)
  playbooks/site.yml   on-prem VM
  playbooks/aws.yml    EC2 instance
  roles/
    baseline/  (defaults, tasks)
    web/       (tasks, handlers, templates)
    monitoring/
    ec2_baseline/  (defaults, tasks)
    ec2_web/       (defaults, tasks, handlers, templates)
```

## Ideas to extend
- Add a second VM to `[onprem]` and run the same playbook against both.
- Add `ansible-lint` and a `--check` run to CI.
