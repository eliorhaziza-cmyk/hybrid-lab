# Troubleshooting log

Problems hit while building the lab, with cause and fix.

| # | Problem | Cause | Fix |
|---|---|---|---|
| 1 | Only 4 GB RAM selectable for pfSense | Wizard minimum | Fine to keep, or lower in VM settings after creation |
| 2 | pfSense installer showed File system / Partition scheme; first install did not boot (`gptboot: No /boot/loader`) | Incomplete first install | Reinstalled with defaults and let it finish |
| 3 | Install looked stuck at "111 MiB to be downloaded" | Online installer, no progress bar | Waited, confirmed network activity |
| 4 | `Cannot connect virtual device sata0:1` | CD/DVD set to a physical drive | Set CD/DVD to "Use ISO image file" |
| 5 | Ubuntu installer: `ens33 autoconfiguration failed` | No DHCP answer | Checked VMnet2, pfSense running, DHCP enabled; retried |
| 6 | `[FAILED] unmounting cdrom` at end of Ubuntu install | Normal in VMs | Disconnected the ISO, pressed Enter |
| 7 | pfSense LAN was 192.168.1.1 | Default config | Console option 2, set 10.10.1.1/24 |
| 8 | Possible clash on 10.10.1.1 | VMware host adapter takes .1 | Set host VMnet2 adapter to 10.10.1.2 |
| 9 | "Enable Maximum MSS" missing | Removed in newer pfSense | Skipped; optional MSS on the VTI interface |
| 10 | Two different public IPs (Windows vs VM) | Proxy on Windows | Disabled the proxy; all showed the same IP |
| 11 | `curl: could not resolve host` after reboot | DNS not ready / misconfigured | Fixed DNS (pfSense resolver and DHCP DNS) |
| 12 | AWS region `eu-central-1-central-1` | Typed over the default in `aws configure` | `aws configure set region eu-central-1` |
| 13 | `terraform plan`: no valid credential sources | `aws login` session not readable by this provider | `aws configure export-credentials --format powershell \| Invoke-Expression` |
| 14 | Apply hung 35+ min, then `ExpiredToken` | Exported token expired mid-run | Clear old `AWS_*` variables, `aws login`, export again, re-apply |
| 15 | VPN connection "tainted" | Interrupted creation | Terraform replaced it (about 3 min) and created the routes |
| 16 | Could not set an IP on the VTI interface page | Newer pfSense takes it from Phase 2 | Entered addresses in Phase 2 only |
| 17 | Gateway already existed (`AWS_VTI_VTIV4`) | Auto-created by pfSense | Used it for the static route; did not add another |
| 18 | No AWS_VTI tab under Firewall rules | VTI traffic is filtered on the IPsec tab | Added the rule on the IPsec tab |
| 19 | 169.254.x.x addresses looked like APIPA | AWS uses a link-local /30 for tunnel inside IPs | Expected; entered as given by Terraform |
| 20 | `terraform destroy` failed with `ExpiredToken` | Token expired again | Clear variables, `aws login`, export, then destroy |

## Lessons
- Verify each layer in order: link, IP, gateway, DNS, then the VPN.
- The AWS Customer Gateway IP must match what pfSense really uses to reach the internet. CGNAT breaks a home VPN.
- Refresh and re-export credentials before long Terraform runs.
- Newer pfSense changed several UI details (VTI addressing, MSS, firewall tabs).
- The VPN and EC2 instance bill while they exist, so destroy after each session.

## Stage 2 (dual tunnels and BGP)

| # | Problem | Cause | Fix |
|---|---|---|---|
| 21 | `terraform apply` failed with "No valid credential sources" in a new session | Exported `aws login` session was gone | Used a dedicated IAM user with a standard access key |
| 22 | Ubuntu could ping 8.8.8.8 but not google.com | VM had no working DNS server | Set DNS on the VM and in the pfSense DHCP server |
| 23 | Tunnel 2 gateway stayed "dynamic" and Pending | Phase 2 offered AES-128 and AES-GCM, but AWS expects AES-256 / SHA2-256 | Set Phase 2 to AES-256, SHA256, PFS 14 only |
| 24 | VTI gateway missing from Status > Gateways | The VTI interface was disabled | Enabled the interface |
| 25 | No firewall tab for the VTI interfaces | VTI traffic is filtered on the IPsec tab | Added rules on the IPsec tab |
| 26 | pfSense refused to disable a Phase 1 for the failover test ("active VTI Phase 2 with an interface assigned") | VTI Phase 2 has an assigned interface | Used Status > IPsec > Disconnect on the tunnel instead (alternatives: disable the VTI interface, or block the AWS endpoint with a floating rule) |

## Stage 3 (hybrid DNS)

| # | Problem | Cause | Fix |
|---|---|---|---|
| 27 | `terraform init` failed with "Invalid block definition" on terraform.tfvars | The SSH public key line was pasted without `ssh_public_key = "..."` | Wrote it as a quoted variable assignment on one line |
| 28 | `terraform destroy` after moving folders: "Required plugins are not installed" | `.terraform` stayed in the old folder | `terraform init` in the new folder, and copy `terraform.tfstate` first so destroy sees the resources |
| 29 | Apply failed: Route 53 record "already exists" | An earlier interrupted apply had created it but state never recorded it | `terraform import aws_route53_record.app <zoneid>_<name>_A`, then apply |
| 30 | A third Resolver endpoint existed in AWS that Terraform did not manage | Same interrupted apply; it keeps billing | Deleted it with `aws route53resolver delete-resolver-endpoint` |
| 31 | `terraform plan` wanted to replace the running EC2 | The SSM AMI parameter pointed at a newer AMI | Added `lifecycle { ignore_changes = [ami] }` |
| 32 | AWS to lab DNS timed out although queries reached pfSense (packet capture showed requests, no replies) | The IPsec-tab firewall rule destination did not cover `10.10.1.1`, so new inbound connections from AWS were dropped | Corrected the rule destination to the lab networks |

## Stage 4 (Ansible)

| # | Problem | Cause | Fix |
|---|---|---|---|
| 33 | Dry run (`--check`) failed on "Could not find the requested service chrony/nginx" | Check mode installs nothing, so the service does not exist yet when the service task looks for it | Added `ignore_errors: "{{ ansible_check_mode }}"` to the service tasks and the nginx reload handler |
| 34 | Timezone task would report `changed` on every run | The VM reports `Etc/UTC` while the default was `UTC` | Set the default to `Etc/UTC` so the second run reports `changed=0` |

## Stage 5 (BGP primary/backup)

| # | Problem | Cause | Fix |
|---|---|---|---|
| 35 | Route-map `BACKUP-OUT` showed `match as-path none` and no set clause, so no prepend appeared in `advertised-routes` | "AS Path Action" was left on "Match AS Path", so the Set AS List value was ignored and the default "none" was saved as a match that matches nothing | Changed the action to the prepend option, saved and applied; checked with `show route-map BACKUP-OUT`, then attached it outbound and ran `clear ip bgp <neighbor> soft out` |
| 36 | `ipsec2` interface counters grew faster than `ipsec1` during a ping test, suggesting the wrong path | The VTI counters were not reliable for this, and `ipsec2` also carries pfSense gateway monitoring pings (about 2 per second) | Used `tcpdump -ni enc0 ... icmp and host <EC2 IP>` and matched the SPIs to the SAD and Overview pages |

## Stage 6 (monitoring)

| # | Problem | Cause | Fix |
|---|---|---|---|
| 37 | `--check` dry run failed on "Install Grafana" ("No package matching 'grafana'") | Check mode adds the Grafana repository only virtually, so the package is not found; the real run worked | Added `ignore_errors: "{{ ansible_check_mode }}"` to that task |
| 38 | Blackbox ICMP probes returned `probe_success 0` in about 1 ms while `ping` worked | The exporter runs as the unprivileged user `prometheus`; `net.ipv4.ping_group_range` was `1 0` (unprivileged ICMP disabled) and a `CAP_NET_RAW` systemd drop-in did not take effect (`CapAmb` stayed empty) | Set `net.ipv4.ping_group_range = 0 2147483647` persistently with `ansible.posix.sysctl` (file `/etc/sysctl.d/99-ping-group.conf`) and removed the drop-in |
| 39 | `http://10.10.1.100:9090/targets` returned "404 page not found" | The Ubuntu Prometheus package serves its classic UI under `/classic/` | Used `/classic/graph` and `/classic/targets`, or the API (`/api/v1/targets`) |
| 40 | The EC2 address, the pfSense DNS override and the monitoring probe changed after every rebuild | AWS assigned the EC2 private IP and the Resolver inbound endpoint IPs from the subnet | Pinned them in Terraform (`ec2_private_ip`, `inbound_resolver_ip1`, `inbound_resolver_ip2`) |
| 41 | `systemctl start lab-web` failed with "Unit lab-web.service not found" after a stop, and `enable` failed with "transient or generated" | The test page was started with `systemd-run`, which creates a transient unit that disappears when stopped and cannot be enabled | Stopped the transient unit, wrote a permanent `/etc/systemd/system/lab-web.service`, then `daemon-reload` and `enable --now` (Terraform `user_data` creates the permanent unit on a fresh build) |
| 42 | Ubuntu root disk at 90% (9.8 GB) after adding Prometheus and Grafana, although the virtual disk is 20 GB | The Ubuntu Server installer made the root logical volume 10 GB and left about 8 GB of the volume group unallocated (`sudo vgs` showed `VFree`) | `sudo lvextend -r -l +100%FREE /dev/ubuntu-vg/ubuntu-lv` (grows the volume and the ext4 filesystem online); optionally `sudo apt clean` to drop the 568 MB package cache |

| 43 | Grafana still showed the old dashboard (old panels, old EC2 address as DOWN) after the new version was provisioned | The browser tab was open since before the change, and the 30 s refresh only reloads data, not the dashboard layout; the time range was also a fixed old window | Reload the whole page (or open the dashboard again from the list) and set the time range to "Last 15 minutes" |
| 44 | Both disk alerts fired and the root disk was back at 90% (10 GB logical volume) | The Ubuntu VM had been reverted to an older VMware snapshot, so the earlier `lvextend` was lost; `sudo vgs` still showed 8.22 GB free | `sudo lvextend -r -l +100%FREE /dev/ubuntu-vg/ubuntu-lv`; the alerts cleared by themselves a few minutes later |
| 45 | `ansible aws -m ping` asked for a key passphrase on every run | The SSH private key `~/.ssh/id_ed25519` is protected by a passphrase | Load it once per session: `eval "$(ssh-agent -s)"` then `ssh-add ~/.ssh/id_ed25519` |
