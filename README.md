# Hybrid Lab: On-Prem (VMware + pfSense) to AWS Site-to-Site VPN

A home lab that imitates hybrid lab (on-premise infrastructure connected to AWS by IPsec" for a cloud / network cloud engineer role.
An on-prem network (VMware Workstation pro, pfSense firewall/router, Ubuntu server) that connected to an AWS VPC over an IPsec VPN (IKEv2, routed VTI). The AWS side is built with Terraform.



## Architecture

```mermaid
flowchart LR
    subgraph ONPREM["On-prem: Lenovo T480, VMware Workstation 17 Pro"]
        U["Ubuntu Server<br/>10.10.1.100"]
        L1["VMnet2 - LAN1<br/>10.10.1.0/24"]
        L2["VMnet3 - LAN2<br/>10.10.2.0/24"]
        P["pfSense<br/>LAN 10.10.1.1 / LAN2 10.10.2.1<br/>WAN 10.100.102.x"]
        U --- L1 --- P
        L2 --- P
    end

    R["Home router<br/>10.100.102.1 (NAT)"]
    P ---|"VMnet0 bridged WAN"| R

    subgraph AWS["AWS eu-central-1"]
        VGW["Virtual Private Gateway"]
        subgraph VPC["VPC 10.20.0.0/16"]
            EC2["Test EC2<br/>10.20.1.125"]
        end
        VGW --- EC2
    end

    R <==>|"IPsec IKEv2 tunnel (NAT-T)<br/>inside /30 in 169.254.0.0/16"| VGW
```

## Repository layout
```
ansible/               Stage 4: roles and playbook for the on-prem Ubuntu VM
terraform/
  stage2-bgp/          VPN with two tunnels connected to BGP by static IPs set (the base lab, unchanged by Stage 3)
  stage3-hybrid-dns/   Same stack plus hybrid DNS (Route 53 Resolver) in dns.tf

Hybrid DNS on AWS lets on-premises networks and Amazon VPCs resolve each other's private domains bidirectionally—usually using Amazon Route 53 Resolver endpoints over AWS Direct Connect or Site-to-Site VPN, as detailed in the AWS Prescriptive Guidance multi-account hybrid DNS pattern.
docs/TROUBLESHOOTING.md ```

Each folder is a complete, independent Terraform stack with its own state. Apply **one at a time**:
destroy `stage2-bgp` before applying `stage3-hybrid-dns`, and the other way round.
The inside tunnel networks and pre-shared keys are the same in both, so pfSense only needs the two
Remote Gateway IPs updated after each apply.

## Tools and versions
| Item | Value |
|---|---|
| Host | Lenovo T480, i7-8550U, 16 GB RAM, SSD |
| Hypervisor | VMware Workstation 17 Pro |
| Firewall/router | pfSense CE 2.9.x (VM: 2 vCPU, 2-4 GB RAM, 16 GB disk, 3 NICs) |
| Server | Ubuntu Server 24.04 LTS |
| IaC | Terraform with the AWS provider ~> 5.0 |
| Cloud | AWS Site-to-Site VPN (static routing), t3.micro test instance |

## IP plan
| Network | CIDR |
|---|---|
| On-prem LAN1 (servers) | 10.10.1.0/24 |
| On-prem LAN2 | 10.10.2.0/24 |
| AWS VPC | 10.20.0.0/16 |
| AWS private subnet | 10.20.1.0/24 |
| Tunnel inside addresses | 169.254.x.x /30 (assigned by AWS per tunnel) |

## Build steps

### 1. VMware virtual networks
Edit > Virtual Network Editor (run as admin):
- VMnet0: bridged to the physical Ethernet adapter (pfSense WAN)
- VMnet2: host-only, 10.10.1.0/24, DHCP off (LAN1)
- VMnet3: host-only, 10.10.2.0/24, DHCP off (LAN2)
- Set the Windows host adapter for VMnet2 to 10.10.1.2 so it does not clash with pfSense at 10.10.1.1.

### 2. pfSense VM
1. VM: guest OS FreeBSD 64-bit, 2 vCPU, 2 GB RAM, 16 GB disk, NICs on VMnet0 (WAN), VMnet2 (LAN), VMnet3 (OPT1).
2. Install with the Netgate installer (it downloads the base system, so the WAN needs internet), then disconnect the ISO and reboot.
3. Console option 2: LAN = 10.10.1.1/24, DHCP range 10.10.1.100-200.
4. Web UI https://10.10.1.1, run the wizard. Untick "Block RFC1918 private networks" on WAN (the WAN is a private home network).
5. Interfaces: add OPT1 as LAN2 (10.10.2.1/24), add a pass rule and a DHCP range (10.10.2.100-200).

### 3. Ubuntu server VM
Ubuntu Server 24.04 on VMnet2. It gets 10.10.1.x from pfSense. Verify:
```bash
ping -c3 10.10.1.1
ping -c3 8.8.8.8
ping -c3 google.com
curl ifconfig.me      # must equal the public IP you will use as the Customer Gateway
```

### 4. Check the public IP (no CGNAT)
Compare the public IP seen from the VM, the router WAN page and any other machine. They must match, and the router WAN IP must not be a private or 100.64.0.0/10 address. Turn off any proxy or VPN first.

### 5. AWS (Terraform)
```bash
cd terraform/stage2-bgp
cp terraform.tfvars.example terraform.tfvars     # set home_public_ip
aws login                                        # or aws configure
terraform init
terraform validate
terraform plan                                   # 12 resources
terraform apply
terraform output
terraform output -raw tunnel1_psk                # keep private
```
If Terraform reports no credentials or ExpiredToken (PowerShell):
```powershell
Remove-Item Env:AWS_ACCESS_KEY_ID, Env:AWS_SECRET_ACCESS_KEY, Env:AWS_SESSION_TOKEN -ErrorAction SilentlyContinue
aws login
aws configure export-credentials --format powershell | Invoke-Expression
```

### 6. pfSense IPsec tunnel (tunnel 1)
Phase 1 (VPN > IPsec > Tunnels):
- IKEv2, interface WAN, remote gateway = `tunnel1_aws_ip`
- Mutual PSK; My identifier = IP address = your public IP; Peer identifier = peer IP address
- AES-256, SHA-256, DH 14, lifetime 28800, DPD on, NAT-T auto

Phase 2:
- Mode: Routed (VTI), local address = `tunnel1_cgw_inside`, remote address = `tunnel1_aws_inside`
- ESP, AES-256, SHA-256, PFS 14, lifetime 3600

Then:
- Interfaces: assign `ipsec1` and enable it (name it AWS_VTI). Its IP comes from Phase 2, not the interface page.
- pfSense auto-creates the gateway (e.g. AWS_VTI_VTIV4). Do not add another.
- Static route: 10.20.0.0/16 via that gateway.
- Firewall > Rules > IPsec: pass 10.20.0.0/16 <-> 10.10.0.0/16.
- Status > IPsec > Connect VPN. AWS shows tunnel 1 UP (tunnel 2 stays DOWN until configured).

### 7. Verify
```bash
ping -c3 <ec2_private_ip>
traceroute -n <ec2_private_ip>     # first hop 10.10.1.1
```

### 8. Clean up (the VPN costs about $0.05/hour while it exists)
```bash
terraform destroy
```
Re-applying creates new tunnel IPs, inside addresses and PSK. Update them in pfSense.

## Stage 2: dual tunnels and BGP

The static-route VPN was upgraded to two IPsec tunnels with dynamic routing (BGP).

```mermaid
flowchart LR
    subgraph ONPREM["On-prem: T480, VMware Workstation"]
        U["Ubuntu Server<br/>10.10.1.100"]
        P["pfSense + FRR<br/>AS 65000<br/>LAN 10.10.1.1 / LAN2 10.10.2.1"]
        U --- P
    end
    R["Home router<br/>NAT"]
    P --- R
    subgraph AWS["AWS eu-central-1 (AS 64512)"]
        VGW["Virtual Private Gateway"]
        EC2["Test EC2<br/>10.20.1.x"]
        VGW --- EC2
    end
    R ==>|"Tunnel 1 IPsec + BGP<br/>169.254.10.2 to .1"| VGW
    R ==>|"Tunnel 2 IPsec + BGP<br/>169.254.11.2 to .1"| VGW
```

### What was built
- Terraform: `static_routes_only = false`, tunnel 2 with the same IKEv2 / AES256 / SHA2-256 / DH14 settings, pinned tunnel inside CIDRs (`169.254.10.0/30`, `169.254.11.0/30`) and pre-shared keys (kept in `terraform.tfvars`, not committed), new outputs for tunnel 2 and the AWS ASN.
- pfSense: second Phase 1 / Phase 2 (routed VTI) with its own interface and gateway, FRR package installed.
- BGP: local AS 65000, router ID 10.10.1.1, two neighbors (`169.254.10.1`, `169.254.11.1`, remote AS 64512), advertising `10.10.1.0/24` and `10.10.2.0/24`. The static route to the VPC was removed.

### Result
- Both BGP sessions are Established.
- pfSense learns `10.20.0.0/16` from AWS via BGP; AWS learns the two lab LANs through route propagation.

### Screenshots
![AWS tunnels status: both tunnels up with BGP routes](terraform/stage3-hybrid-dns/docs/images/aws-tunnels-status.png)

![pfSense IPsec status](terraform/stage3-hybrid-dns/docs/images/pfsense-status-ipsec.png)

![BGP summary on pfSense: two established neighbors](terraform/stage3-hybrid-dns/docs/images/bgp-summary-pfsense.png)

![Lab VMs in VMware](terraform/stage3-hybrid-dns/docs/images/vms.png)

### Route exchange
| Direction | Prefixes |
|---|---|
| pfSense to AWS | 10.10.1.0/24, 10.10.2.0/24 |
| AWS to pfSense | 10.20.0.0/16 |

### Failover test
Method: with a continuous ping running from the Ubuntu VM to the test EC2 instance, tunnel 1 (the active path) was taken down from Status > IPsec > Disconnect. pfSense refuses to disable a Phase 1 that has an active VTI Phase 2 with an assigned interface, so disconnecting from the status page was used instead.

Checks and result:
- `show ip route 10.20.0.0/16` moved to the other tunnel's next hop (`169.254.11.1` via `ipsec2`).
- `show ip bgp summary` showed the failed neighbor down and the other neighbor still established.
- Connectivity to the EC2 instance recovered over the second tunnel, and returned to normal after tunnel 1 was reconnected.
- The advertised routes list contains only the two lab LANs, plus the AWS VPC prefix echoed back to AWS, which AWS ignores (its own AS is in the path). The home network is not advertised.

![pfSense route to the VPC after failover, via the second tunnel](terraform/stage3-hybrid-dns/docs/images/show-ip-route.png)

![Ping and traceroute to the EC2 instance during failover](terraform/stage3-hybrid-dns/docs/images/ping-trace-towards-ec2.jpg)

### Rebuild checklist (after each terraform apply)
Inside addresses and PSKs are pinned, so only the AWS public tunnel IPs change:
- Phase 1 Remote Gateway for tunnel 1 (`tunnel1_aws_ip`)
- Phase 1 Remote Gateway for tunnel 2 (`tunnel2_aws_ip`)

### Not done yet
Hybrid DNS, Ansible, monitoring and the primary/backup preference were added in later stages (3, 4 and 5).

## Stage 3: hybrid DNS (Route 53 Resolver)

Direction	Path:

Lab → AWS	Ubuntu → pfSense Inbound → forwards aws.lab.internal → Route 53 inbound endpoint (ENIs in your VPC, reached over the VPN) → private zone record app.aws.lab.internal → EC2 IP

AWS → Lab	EC2 → VPC resolver → outbound endpoint + forwarding rule for onprem.lab.internal → over the VPN to pfSense 10.10.1.1 → host override ubuntu.onprem.lab.internal → 10.10.1.100

Folder: `terraform/stage3-hybrid-dns` (the Stage 2 stack plus `dns.tf`). Run it instead of `stage2-bgp`, not together with it.

```mermaid
flowchart LR
    subgraph ONPREM["On-prem"]
        U["Ubuntu 10.10.1.100"]
        P["pfSense Unbound 10.10.1.1<br/>host override: ubuntu.onprem.lab.internal<br/>domain override: aws.lab.internal"]
        U --> P
    end
    subgraph AWS["AWS VPC 10.20.0.0/16"]
        IN["Resolver INBOUND endpoint<br/>2 ENIs"]
        OUT["Resolver OUTBOUND endpoint<br/>2 ENIs + rule onprem.lab.internal"]
        Z["Private zone aws.lab.internal<br/>app -> test EC2"]
        EC2["Test EC2"]
        IN --> Z
        EC2 --> OUT
    end
    P -->|"aws.lab.internal via VPN"| IN
    OUT -->|"onprem.lab.internal via VPN"| P
```

| Direction | Mechanism |
|---|---|
| Lab to AWS | pfSense domain override forwards `aws.lab.internal` to the inbound endpoint IPs |
| AWS to lab | Resolver rule forwards `onprem.lab.internal` through the outbound endpoint to pfSense `10.10.1.1:53` |

### How the hybrid DNS flows work

**Unbound** is the DNS software behind pfSense's *DNS Resolver* service (Services > DNS Resolver). It answers lab clients, forwards some domains elsewhere, and holds the host overrides.

**Route 53 Resolver endpoints** connect the two DNS worlds across the VPN. The names describe the direction from AWS's point of view:
- **Inbound endpoint:** queries come *into* AWS from outside (the lab).
- **Outbound endpoint:** queries go *out of* AWS to an outside DNS server (the lab).

#### Lab to AWS (inbound endpoint)
Example: the Ubuntu VM looks up `app.aws.lab.internal`.

1. Ubuntu asks pfSense (`10.10.1.1`), its DNS server, for `app.aws.lab.internal`.
2. Unbound finds the **domain override** for `aws.lab.internal`, which points to the IPs of the Route 53 inbound endpoint.
3. Unbound forwards the query over the IPsec tunnel to the inbound endpoint. The access list and the IPsec firewall rule must allow it.
4. The endpoint (network interfaces in the VPC) passes the query to Route 53, which resolves it from the private hosted zone `aws.lab.internal`.
5. The answer (the EC2 private IP) returns over the tunnel to Unbound, then to Ubuntu.

#### AWS to lab (outbound endpoint)
Example: the EC2 instance looks up `ubuntu.onprem.lab.internal`.

1. The EC2 instance asks the VPC's built-in resolver (the Amazon-provided DNS at the VPC base address plus 2).
2. The resolver matches the **forwarding rule** for `onprem.lab.internal`.
3. The rule sends the query through the **outbound endpoint** to the target IP `10.10.1.1`, port 53, over the VPN.
4. pfSense's Unbound answers from its **host override** for `ubuntu.onprem.lab.internal`, which returns `10.10.1.100`. The access list must allow `10.20.0.0/16`.
5. The answer returns over the tunnel and the resolver gives it to the EC2 instance.

| | Lab to AWS | AWS to lab |
|---|---|---|
| Who asks | Lab client | EC2 instance |
| Lab-side component | Unbound domain override | Unbound host override and access list |
| AWS-side component | Inbound endpoint and private hosted zone | Outbound endpoint and forwarding rule |
| Transport | IPsec tunnel | IPsec tunnel |

pfSense settings used: DNS Resolver enabled on all interfaces, outgoing interface LAN, host override `ubuntu.onprem.lab.internal` -> `10.10.1.100`, domain override `aws.lab.internal` -> inbound endpoint IP, access list allowing `10.20.0.0/16`, and an IPsec-tab firewall rule allowing `10.20.0.0/16` to the lab networks.

Verified both directions:
- Lab to AWS: `nslookup app.aws.lab.internal 10.10.1.1` (queried through pfSense) returns the test instance IP.
- AWS to lab: from the test EC2 (logged in over the tunnel), `resolvectl query ubuntu.onprem.lab.internal` returns `10.10.1.100`; `getent hosts app.aws.lab.internal` returns the instance IP from the private zone.

### Screenshots
![pfSense DNS Resolver settings](terraform/stage3-hybrid-dns/docs/images/pfsense-dns-resolver-config.png)

![pfSense access list allowing the AWS VPC](terraform/stage3-hybrid-dns/docs/images/access-list.png)

![pfSense host and domain overrides](terraform/stage3-hybrid-dns/docs/images/pfsense-dns-config.png)

![Route 53 inbound endpoint](terraform/stage3-hybrid-dns/docs/images/aws-dns-inbound-resolver.jpg)

![Route 53 outbound endpoint](terraform/stage3-hybrid-dns/docs/images/aws-dns-resolver-outbound.jpg)

![Resolver forwarding rule for onprem.lab.internal](terraform/stage3-hybrid-dns/docs/images/aws-rule.jpg)

![Lab to AWS: nslookup from Ubuntu](terraform/stage3-hybrid-dns/docs/images/nslookup-from-ubuntu-to-ec2.jpg)

![DNS queries from AWS arriving at pfSense over IPsec](terraform/stage3-hybrid-dns/docs/images/packet-capture.png)

![AWS to lab: resolving ubuntu.onprem.lab.internal from the EC2 instance](terraform/stage3-hybrid-dns/docs/images/dns-aws-to-on-prem-lab.jpg)

![Resolving the private zone from the EC2 instance](terraform/stage3-hybrid-dns/docs/images/aws-dns-resolve-from-aws.jpg)

Cost note: Resolver endpoints bill per ENI-hour (four ENIs here), so run this stack only for test sessions and destroy it afterwards.

## Stage 4: configuration management (Ansible)

Terraform builds the AWS side; Ansible configures the on-prem servers. The playbook runs on the Ubuntu VM against itself (`ansible_connection=local`), pulled straight from this repo.

Folder: `ansible/` (inventory, `playbooks/site.yml`, roles `baseline` and `web`).

| Role | What it does |
|---|---|
| `baseline` | Updates the apt cache, installs curl, vim, htop, chrony, dnsutils, traceroute and net-tools, sets the timezone to `Etc/UTC`, keeps chrony running, writes the MOTD |
| `web` | Installs nginx, deploys a templated landing page, keeps nginx running and enabled, reloads it through a handler when the page changes |

Run (on the Ubuntu VM):
```bash
sudo apt update && sudo apt install -y ansible git
git clone https://github.com/eliorhaziza-cmyk/hybrid-lab.git
cd hybrid-lab/ansible
ansible onprem -m ping
ansible-playbook playbooks/site.yml --check --diff -K   # dry run
ansible-playbook playbooks/site.yml -K                  # apply
ansible-playbook playbooks/site.yml -K                  # again: changed=0
```

Verified:
- Dry run: `failed=0`, nothing modified.
- First apply: packages installed, timezone, chrony, MOTD, nginx and landing page configured.
- Second apply: `ok=9 changed=0 failed=0`, which shows the playbook is idempotent.
- `curl http://localhost` returns the Ansible-managed page; `systemctl is-active nginx chrony` reports `active` for both.

Recovery tested on 2026-12-27 on the lab VM after reverting it to a VMware snapshot taken before Ansible was used (no repo clone, nginx and the baseline packages missing): `git clone` then `bash hybrid-lab/ansible/bootstrap.sh` gave `changed=5` on the first run and `changed=0` on the second, with the landing page served and nginx and chrony active. The Ubuntu `ansible` package (not only `ansible-core`) is used because it bundles the `community.general` collection that the timezone task needs.

Drift test (2026-12-27): the landing page was overwritten, nginx stopped, `htop` removed and `/etc/motd` edited by hand. One playbook run reported `changed=5` and restored all four (plus the nginx reload handler); the next run reported `changed=0`.

### Ansible on the AWS side (over the VPN)

The same Ubuntu VM also configures the test EC2 instance (Amazon Linux 2023) through the tunnel: inventory group `[aws]` (`lab-ec2`, `10.20.1.50` pinned by Terraform, user `ec2-user`, key pair `hybrid-lab`) and its own playbook `ansible/playbooks/aws.yml`. It is separate from `site.yml`, so recovering the on-prem VM never depends on AWS being up.

| Role | What it does |
|---|---|
| `ec2_baseline` | Sets the timezone, keeps chrony running, writes the MOTD |
| `ec2_web` | Keeps the test page, the `lab-web` systemd unit and the service in the desired state (a handler restarts the service when the unit changes) |

The VPC has no NAT, so these roles install no packages (`dnf` cannot reach the internet); they only manage what is already on the AMI. Terraform `user_data` still builds the first version of the page and service, so a fresh instance works on its own, and Ansible then takes over. The SSH key has a passphrase, so load it once per session with `eval "$(ssh-agent -s)"` and `ssh-add ~/.ssh/id_ed25519`. After a rebuild the host key changes: run `ssh-keygen -R 10.20.1.50`.
```bash
ansible aws -m ping                                  # pong over the VPN
ansible-playbook playbooks/aws.yml --check --diff    # dry run
ansible-playbook playbooks/aws.yml                   # apply (no -K: ec2-user has passwordless sudo)
ansible-playbook playbooks/aws.yml                   # again: changed=0
```

Verified (2026-12-31): the dry run and the first apply reported `changed=3`, the second apply `ok=8 changed=0 failed=0`.

Drift test: the web service was stopped and the page overwritten by hand on the EC2 instance. The Grafana HTTP panel turned DOWN while both ping targets and both DNS checks stayed UP (so the network was fine and only the application was broken). One run of `aws.yml` reported `changed=2` (page and service), `curl http://10.20.1.50/` returned the managed page again and the panel went back to UP.

![Grafana during the drift test: the HTTP check is DOWN while the ping and DNS checks are UP](terraform/stage3-hybrid-dns/docs/images/ansible-ec2-drift-down.png)

![Grafana after Ansible repaired the EC2 web service: the HTTP check is UP again](terraform/stage3-hybrid-dns/docs/images/ansible-ec2-drift-up.png)

## Stage 5: BGP primary/backup path policy

Both tunnels carried equal routes, so FRR picked tunnel 1 only as a tie-break ("older path"). Policy now makes tunnel 1 the primary path and tunnel 2 the backup, in both directions. No Terraform change: this is pfSense (FRR) configuration only.

| Direction | Tool | Where |
|---|---|---|
| Lab to AWS | Local preference 200 on routes learned from tunnel 1 | Route-map `PRIMARY-IN`, inbound on neighbor `169.254.10.1` |
| AWS to lab | AS-path prepend `65000 65000 65000` on routes advertised over tunnel 2 | Route-map `BACKUP-OUT`, outbound on neighbor `169.254.11.1` |

Local preference is only meaningful inbound (it is never sent to an eBGP peer). The prepend has to be outbound, because it changes what AWS sees when it chooses the return path.

pfSense settings: Services > FRR Global/Zebra > Route Maps.
- `PRIMARY-IN`: permit, sequence 10, Set Local Preference `200`.
- `BACKUP-OUT`: permit, sequence 10, BGP AS Paths: AS Path Action set to the **prepend** option (not "Match AS Path"), Set AS List `65000 65000 65000`.
- Attach both under Services > FRR BGP > Neighbors, then apply and refresh with `clear ip bgp * soft`.

Checks (`vtysh -c "..."` in Diagnostics > Command Prompt):
- `show route-map BACKUP-OUT` shows no match clause and `as-path prepend 65000 65000 65000`.
- `show ip bgp 10.20.0.0/16` shows `localpref 200` on the tunnel 1 path, marked best (Local Pref), and no longer `multipath`.
- `show ip bgp neighbors 169.254.11.1 advertised-routes` shows the lab prefixes with `65000 65000 65000`; the list for `169.254.10.1` has no prepend.
- `show ip route 10.20.0.0/16` shows `169.254.10.1 via ipsec1`.

### Proving which tunnel carries the ping
The FRR and kernel interface counters were not reliable here (`ipsec2` also carries pfSense gateway monitoring pings, about two per second). A capture on the IPsec capture point shows the SPI of the tunnel each packet used:
```
timeout 15 tcpdump -ni enc0 -c 10 icmp and host <EC2 private IP>
```
Match the SPIs to Status > IPsec > SADs (outbound and inbound SPI per peer) and to Status > IPsec > Overview (peer IP per tunnel). Requests carried the tunnel 1 outbound SPI and replies the tunnel 1 inbound SPI, so both directions used tunnel 1. SPIs change after a renegotiation or rekey, so capture and check the SAD page in the same session.

### Failover test result
A continuous ping from the Ubuntu VM to the test EC2 instance, with tunnel 1 disconnected from Status > IPsec and reconnected later:

| Phase | Result |
|---|---|
| Before | Replies on tunnel 1, about 66 ms |
| Tunnel 1 disconnected | 23 consecutive pings lost (about 23 s), then traffic resumed on tunnel 2 (SPIs changed) |
| Tunnel 1 reconnected | One ping lost around the switch back; the route returned to `169.254.10.1 via ipsec1` with no manual action |
| After | `show ip bgp summary`: both neighbors Established; capture shows tunnel 1 SPIs in both directions |

Total for the run: 284 sent, 260 received (8.45% loss), all from the single outage. Latency was elevated for a while after the switch back and settled to normal.

### Limits and ideas
- The 23 second gap is roughly the BGP hold time (the sessions wait for missed keepalives). Lowering the keepalive and hold timers on the pfSense neighbors, or using BFD, would shorten it; AWS caps how low the negotiated value can go.
- Failback is automatic because local preference always favors tunnel 1 once its route returns.

## Stage 6: monitoring (Prometheus and Grafana)

The Ubuntu VM runs the monitoring stack, installed and configured by the `monitoring` Ansible role (`ansible/roles/monitoring/`), so it is rebuilt together with the rest of the VM. It watches both sides of the hybrid lab from the on-prem end.

```mermaid
flowchart LR
    subgraph ONPREM["Ubuntu VM 10.10.1.100"]
        P["Prometheus :9090"]
        B["Blackbox exporter :9115"]
        N["Node exporter :9100"]
        G["Grafana :3000"]
        P --> B
        P --> N
        G --> P
    end
    B -->|"ping"| PF["pfSense 10.10.1.1"]
    B -->|"DNS query"| PF
    B -->|"ping over the VPN"| EC2["Test EC2 10.20.1.50"]
```

| Check | How | What it proves |
|---|---|---|
| Ping to pfSense | blackbox ICMP probe | The LAN gateway is reachable (about 3 ms) |
| Ping to the EC2 instance | blackbox ICMP probe | The VPN path and BGP routes work (about 70 ms) |
| `app.aws.lab.internal` through pfSense | blackbox DNS probe | Lab to AWS DNS works (domain override and inbound endpoint) |
| `ubuntu.onprem.lab.internal` through pfSense | blackbox DNS probe | pfSense host override answers (the AWS-to-lab direction is tested from the EC2 side) |
| Ubuntu CPU, memory, disk | node exporter | VM health |

The Grafana dashboard "Hybrid lab overview" is provisioned from the repo (`ansible/roles/monitoring/files/hybrid-lab-dashboard.json`), with a data source of fixed uid `prometheus`.

Run (on the Ubuntu VM):
```bash
cd ~/hybrid-lab/ansible
ansible-playbook playbooks/site.yml -K
```
Terraform pins the EC2 private IP to `10.20.1.50`, which is the role's default probe target. Override it with `-e monitoring_ec2_ip=<ip>` only if you changed `ec2_private_ip`.

Verify:
- `systemctl is-active prometheus prometheus-node-exporter prometheus-blackbox-exporter grafana-server` reports `active` four times.
- `curl -s "localhost:9115/probe?module=icmp&target=10.10.1.1" | grep probe_success` prints `probe_success 1`.
- `curl -s localhost:9090/api/v1/targets | grep -o '"health":"[a-z]*"' | sort | uniq -c` shows six targets `up`.
- Prometheus: `http://10.10.1.100:9090/classic/graph` (this package serves the classic UI under `/classic/`; targets are at `/classic/targets`).
- Grafana: `http://10.10.1.100:3000`, dashboard "Hybrid lab overview". Change the default `admin` password at first login and never commit it.

Idempotency: the second playbook run reports `changed=0`.

HTTP check: Terraform opens port 80 from the lab networks and starts a small test web page (`lab-web`, Python's built-in web server, because the private VPC has no NAT for package downloads). The blackbox `http_2xx` probe requests `http://<EC2 private IP>/` across the VPN, so no public IP is needed. Two dashboard panels show UP/DOWN, the response time and the HTTP status code.

Validation tests (2026-12-28):
- Stopping `lab-web` on the EC2 instance turned the HTTP panel to DOWN within a few seconds while both ping targets stayed UP; starting it again restored it within a few seconds. This separates "the web server is down" from "the network is down".

![Grafana dashboard with the HTTP check DOWN after stopping the web service on the EC2 instance, while both ping targets and both DNS checks stay UP](terraform/stage3-hybrid-dns/docs/images/monitoring-http-down.png)

![Grafana dashboard with the HTTP check back to UP after starting the web service again](terraform/stage3-hybrid-dns/docs/images/monitoring-http-up.png)

Note: this check measures availability and response time, not traffic volume. Bytes and requests per second need the node exporter on the EC2 instance (phase B).

Disk space: the 10 GB root volume reached 90% after the monitoring stack was installed; the unallocated space in the volume group was added to it with `lvextend` (see troubleshooting entry 42). Prometheus data itself stays small (about 19 MB after a day).

### Disk usage alerts

Prometheus loads `/etc/prometheus/alerts.yml` (template `ansible/roles/monitoring/templates/alerts.yml.j2`, checked with `promtool check rules` before it is installed). Two rules watch the root filesystem of the monitoring VM:

| Alert | Fires when | Severity |
|---|---|---|
| `DiskUsageHigh` | root disk above 80% for 5 minutes | warning |
| `DiskUsageCritical` | root disk above 90% for 5 minutes | critical |

The thresholds are role variables (`monitoring_disk_warn_percent`, `monitoring_disk_crit_percent`). The dashboard disk panel draws the 80% and 90% lines, and an "Active alerts" panel counts the firing alerts (`count(ALERTS{alertstate="firing"}) or vector(0)`). Prometheus shows the rule state at `http://10.10.1.100:9090/classic/alerts`. There is no Alertmanager, so nothing is sent by email or chat; the alerts are visible in Prometheus and on the dashboard.

A real incident proved them (2026-12-31): after the Ubuntu VM was reverted to an older VMware snapshot, the root logical volume was back to 10 GB (the earlier `lvextend` lived only in the reverted state), the disk was at 90% and both alerts fired by themselves. After `sudo lvextend -r -l +100%FREE /dev/ubuntu-vg/ubuntu-lv` the disk dropped to about 50% and the alerts cleared within a few minutes.

![Grafana dashboard with the Active alerts panel showing 2 firing alerts while the root disk is above the 90% line](terraform/stage3-hybrid-dns/docs/images/monitoring-disk-alerts-firing.png)

![Grafana dashboard after extending the logical volume: disk about 50%, Active alerts at 0](terraform/stage3-hybrid-dns/docs/images/monitoring-disk-alerts-cleared.png)

![Prometheus alerts page with DiskUsageCritical and DiskUsageHigh inactive](terraform/stage3-hybrid-dns/docs/images/monitoring-prometheus-alerts-inactive.png)

Not done yet:
- Node exporter on pfSense and on the EC2 instance (needs a security group rule for port 9100 in Terraform).
- VPN tunnel state from CloudWatch through an exporter (needs AWS credentials).
- Alerts for the probes (ping, DNS, HTTP down) and notifications through Alertmanager.
- Growing the logical volume automatically with Ansible, so a snapshot revert cannot bring the small disk back.

## Rebuild after terraform destroy and apply

Terraform pins everything it can: the pre-shared keys and inside tunnel networks (`terraform.tfvars`), the EC2 private IP (`ec2_private_ip`, default `10.20.1.50`) and, in the Stage 3 stack, the Resolver inbound endpoint IPs (`inbound_resolver_ip1` and `inbound_resolver_ip2`, defaults `10.20.1.10` and `10.20.2.10`).

What still has to be updated by hand:
1. The two AWS tunnel public IPs (`terraform output`), in pfSense Phase 1 Remote Gateway for tunnel 1 and tunnel 2. Then Status > IPsec > Connect if a tunnel does not come up by itself.
2. After a rebuild of an older stack that did not have the pinned addresses: the domain override for `aws.lab.internal` (Stage 3) and the monitoring probe target.
3. If SSH reports a changed host key for the EC2 address, run `ssh-keygen -R <ip>`.

Then check `show ip bgp summary` (two Established neighbors), `show ip route 10.20.0.0/16`, a ping to the EC2 address, and the "Hybrid lab overview" dashboard.

Changing a pinned IP on a running stack makes Terraform replace the instance or the endpoint, so apply these variables to a freshly applied stack, not to one in use.

### Rebuild test with pinned IPs (2026-12-31)

The stack was destroyed (20 resources) and applied again from the updated `.tf` files (`terraform plan`: 20 to add, EC2 `10.20.1.50`, inbound endpoints `10.20.1.10` and `10.20.2.10`). The only manual change on pfSense was the two new tunnel public IPs.

Results:
- Ping from the Ubuntu VM to `10.20.1.50`: 0% loss, about 66 ms, TTL 126 (through the tunnel).
- `curl http://10.20.1.50/` returned the test page: the `lab-web` service came up by itself from `user_data`, with no manual fix on the instance.
- The monitoring probe target changed from the old EC2 address to `10.20.1.50` by running the playbook once with `-e monitoring_ec2_ip=10.20.1.50 -K` (the role default now matches the pin, so later runs do not need the override).
- All Prometheus targets and the dashboard panels came back UP.

The playbook needs the sudo password: run it with `-K` when the cached sudo credentials have expired (`sudo: a password is required`).

## Backup and recovery

A VMware snapshot is not a backup: it is stored inside the VM's own folder, so deleting the VM deletes its snapshots as well. Each part of the lab is recovered a different way.

| Part | What protects it | Recovery |
|---|---|---|
| AWS side | Terraform in this repo (`terraform/stage2-bgp` or `stage3-hybrid-dns`) | `terraform apply`, then update the two tunnel public IPs on pfSense |
| Ubuntu VM | Ansible roles in `ansible/` | Install Ubuntu, set the network and user, install `ansible` and `git`, clone the repo, run `playbooks/site.yml` |
| pfSense | Exported config XML (kept private) | Install pfSense, assign WAN/LAN/LAN2 to the same NICs, restore the XML |
| Whole VMs | Copies of the VM folders or OVF exports on another disk | Copy back or import, then power on |

### pfSense configuration backup
1. Go to Diagnostics > Backup & Restore, choose "Backup area: All", download the configuration XML.
2. Repeat after every change that matters (new tunnel, BGP, DNS or firewall rules).
3. The file contains the pre-shared keys, so **never commit it**. Store it outside the repo, on an encrypted disk, or in a password manager. `.gitignore` blocks the default pfSense file name (`config-*.xml`), but still keep it out of the repository folder.
4. Restore: on a fresh install, finish the console interface assignment first, then Diagnostics > Backup & Restore > Restore configuration. If the NIC order differs, fix the interface assignments afterwards.
5. After a restore, the AWS tunnel public IPs may no longer match a rebuilt AWS stack. Update both Remote Gateway values, then check `show ip bgp summary`.

### VM copies
- Shut the VM down, then copy its folder (the `.vmx` and `.vmdk` files) to another disk, or use File > Export to OVF.
- A copy of a running or snapshotted VM can be inconsistent, so power off first.
- Keep at least one copy off the T480.

### Rebuild order after losing everything local
1. Recreate the VMware virtual networks (VMnet2 and VMnet3 host-only, VMnet0 bridged).
2. Restore the pfSense VM (VM copy or fresh install plus config XML).
3. Restore or rebuild the Ubuntu VM and run the Ansible playbook.
4. `terraform apply` from this repo, using your private `terraform.tfvars`.
5. Update the two Remote Gateway IPs on pfSense, then verify BGP, routes, ping and DNS.

### Recover the Ubuntu VM from this repo
Reinstall Ubuntu Server (hostname `ubuntu-lan1`, NIC on VMnet2, address 10.10.1.100, ideally a static DHCP mapping in pfSense), then:
```bash
sudo apt update && sudo apt install -y git
git clone https://github.com/eliorhaziza-cmyk/hybrid-lab.git
bash hybrid-lab/ansible/bootstrap.sh
```
After a fresh Ubuntu Server install, check `sudo vgs`: the installer often leaves part of the disk unallocated. If `VFree` shows free space, run `sudo lvextend -r -l +100%FREE /dev/ubuntu-vg/ubuntu-lv` before installing the monitoring stack (Prometheus and Grafana need about 1 GB).

Restored: everything defined in the Ansible roles. Not restored: personal files, `~/.ssh` keys (keep a private backup of the EC2 private key) and manual changes that were never added to a role.

### What is not automated
pfSense (IPsec VTI, FRR BGP, DNS overrides, firewall rules) is configured through the web interface, so its recovery relies on the config XML. Anything set by hand on Ubuntu and not written into an Ansible role would be lost, so new manual changes should be added to a role.

## Problems hit and fixes
See [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md).

## Next steps
1. Extend Ansible to more hosts (a second on-prem VM); use it to deploy node exporter to the EC2 instance (monitoring phase B)
2. Monitoring phase B and C: node exporter on pfSense and EC2, CloudWatch VPN tunnel metrics, probe alerts and Alertmanager
3. Optional: Proxmox/KVM, k3s, Active Directory with Entra sync, backups to S3

## Security notes
- `terraform.tfvars`, state files and the pre-shared key must never be committed (see `.gitignore`).
- Do not publish your real public IP, AWS account ID or access keys. Use placeholders in screenshots.
- Delete or rotate IAM access keys when the lab is finished and keep MFA on.
