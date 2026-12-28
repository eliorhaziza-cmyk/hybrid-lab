---
name: hybrid-lab
description: Build, rebuild, verify, troubleshoot or document the on-prem (VMware Workstation + pfSense + Ubuntu) to AWS Site-to-Site VPN hybrid lab with BGP, Route 53 hybrid DNS and Ansible. Use when the user mentions the hybrid lab, pfSense IPsec/BGP/FRR, the AWS VPN tunnels, Route 53 Resolver, the lab's Terraform stages, or its Ansible roles.
---

# Hybrid lab: on-prem to AWS

Public repo: https://github.com/eliorhaziza-cmyk/hybrid-lab (Mac copy: `~/Desktop/claude/hybrid-lab on prem+AWS`).
Read the repo's `README.md` and `docs/TROUBLESHOOTING.md` (34 numbered problems and fixes) before advising; they are the source of truth.

## Where things run
- **Mac:** git, docs, editing the repo. Never runs the lab.
- **Lenovo T480 (Windows, VMware Workstation 17 Pro, 16 GB):** pfSense VM, Ubuntu VM, and the Terraform working folder with the real `terraform.tfvars` and state.
- **Ubuntu VM (`ubuntu-lan1`, 10.10.1.100):** runs Ansible against itself, cloned from GitHub.
- The user prefers to **run commands themselves**: give exact commands, ask for output, do not run lab commands for them. Editing repo files and explaining are fine.

## Architecture and plan
- VMnet0 bridged (pfSense WAN), VMnet2 host-only 10.10.1.0/24 (LAN), VMnet3 host-only 10.10.2.0/24 (LAN2). Windows host adapter on VMnet2 uses 10.10.1.2 (pfSense is 10.10.1.1).
- AWS: VPC 10.20.0.0/16 (private), VGW, Site-to-Site VPN with 2 tunnels, BGP (`static_routes_only = false`), test EC2. AWS ASN 64512, pfSense AS 65000.
- Inside tunnel CIDRs pinned: `169.254.10.0/30` and `169.254.11.0/30` (AWS .1, pfSense .2). PSKs pinned in gitignored `terraform.tfvars`, so they survive rebuilds.
- pfSense: routed VTI IPsec (IKEv2, AES256/SHA256/DH14, PFS14), FRR package for BGP, Unbound DNS Resolver.

## Stages (apply ONE Terraform stack at a time; each has its own state)
1. Single tunnel, static route (base lab).
2. `terraform/stage2-bgp`: dual tunnels + BGP, failover test via Status > IPsec > Disconnect.
3. `terraform/stage3-hybrid-dns`: Stage 2 plus Route 53 Resolver (inbound + outbound endpoints, forward rule `onprem.lab.internal` to 10.10.1.1:53, private zone `aws.lab.internal`). Screenshots live in `terraform/stage3-hybrid-dns/docs/images/`.
4. `ansible/`: roles `baseline` and `web`, inventory `ubuntu-lan1 ansible_connection=local`.
5. BGP path policy (pfSense only): `PRIMARY-IN` local-pref 200 inbound on 169.254.10.1, `BACKUP-OUT` AS-path prepend `65000 65000 65000` outbound on 169.254.11.1. In the route-map form set AS Path Action to the prepend option, not Match. Prove the path with `tcpdump -ni enc0 icmp and host <EC2 IP>` and match SPIs to Status > IPsec > SADs; interface counters are unreliable (dpinger pings on ipsec2). Failover gap about 23 s (BGP hold time).

6. Monitoring (Ansible role `monitoring`): Prometheus :9090 (classic UI under /classic/), Grafana :3000 (dashboard 'Hybrid lab overview', change the admin password), blackbox exporter :9115 (ICMP needs sysctl net.ipv4.ping_group_range = 0 2147483647), node exporter :9100.

## Rebuild checklist (after each `terraform apply`)
Terraform pins the EC2 private IP (10.20.1.50) and, in Stage 3, the Resolver inbound IPs (10.20.1.10, 10.20.2.10). Only the two AWS tunnel public IPs change. Update pfSense Phase 1 Remote Gateway for tunnel 1 and tunnel 2, then verify:
- `show ip bgp summary` (both neighbors Established, 169.254.10.1 and 169.254.11.1)
- `show ip route 10.20.0.0/16` (learned via BGP)
- ping/traceroute Ubuntu to the EC2 instance
- Stage 3 DNS: `nslookup app.aws.lab.internal 10.10.1.1` from Ubuntu; `resolvectl query ubuntu.onprem.lab.internal` from EC2.

## Verification and tests
- Failover: continuous ping, disconnect tunnel 1, confirm route moves to `169.254.11.1 via ipsec2`, ping recovers, reconnect.
- Ansible: `--check --diff -K`, apply, apply again (expect `changed=0`), then drift tests (break a file, stop nginx, remove htop, rerun and confirm only the broken items change).

## Known gotchas (details in TROUBLESHOOTING.md)
- AWS credentials: use a standard IAM access key (`Terraformlab`); `aws login` session tokens expire (ExpiredToken).
- pfSense firewall rules for VTI go on the **IPsec tab**; the destination must cover the lab networks or AWS-to-lab DNS silently times out.
- A VTI Phase 1 with an active Phase 2 cannot be disabled; use Disconnect.
- Interrupted applies leave orphans (Route 53 record, stray resolver endpoint). Use `terraform import` or delete via CLI.
- `lifecycle { ignore_changes = [ami] }` on the EC2 avoids replacement when the AMI updates.
- Ansible: service tasks and the nginx handler use `ignore_errors: "{{ ansible_check_mode }}"`; timezone default is `Etc/UTC` to keep runs idempotent.

## Cost and cleanup
- VPN about $0.05 per connection-hour. Resolver endpoints about $0.125 per ENI-hour (4 ENIs, about $0.50/h). Destroy when not testing (`terraform destroy`), then check the AWS Billing page and look for stray endpoints.

## Backup and recovery
- A VMware snapshot is stored inside the VM folder, so deleting the VM deletes it. It is not a backup.
- **pfSense:** Diagnostics > Backup & Restore, download the config XML after every important change. It contains the PSKs: keep it outside the repo (`.gitignore` blocks `config-*.xml`), in a password manager or on an encrypted disk. Restore on a fresh install after the console interface assignment, then fix NIC order if needed and update the two AWS Remote Gateway IPs.
- **VM copies:** power off, copy the VM folder (`.vmx`/`.vmdk`) or File > Export to OVF, keep one copy off the T480.
- **Ubuntu:** reinstall the OS, set network/user (10.10.1.100, ideally a static DHCP mapping in pfSense), install git, clone the repo, run `bash hybrid-lab/ansible/bootstrap.sh` (installs ansible, applies the playbook twice). Personal files and `~/.ssh` keys (EC2 private key) are not restored. Manual changes not in a role are lost, so add them to a role.
- **Rebuild order:** VMware networks (VMnet0 bridged, VMnet2/VMnet3 host-only), pfSense (VM copy or install + config XML), Ubuntu + Ansible, `terraform apply` with the private tfvars, update the two Remote Gateway IPs, verify BGP/routes/ping/DNS.
- pfSense (VTI IPsec, FRR BGP, DNS overrides, firewall rules) is not automated; its recovery relies on the config XML.

## Security rules (always)
- Never commit `terraform.tfvars`, `*.tfstate*`, `.terraform/`, keys or PSKs. Only `.example` tfvars are tracked.
- Never print or ask for PSKs, access keys or the home public IP in chat; do not put them in commands that echo to output.
- Screenshots: hide public IPs, tunnel outside IPs, AWS account ID and PSKs with **solid boxes**, not scribbles. Private IPs (10.x, 169.254.x) are fine.
- Commits use the GitHub noreply email. Check `git status` before committing; avoid committing `.DS_Store`.

## Possible next stages
BGP local preference (tunnel 1 primary, tunnel 2 backup), Prometheus + Grafana across both sides, Ansible for the EC2 instance, remote Terraform state (S3), a CV/LinkedIn summary of the project.
