terraform {
  required_version = ">= 1.5"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.region
}

resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_hostnames = true
  tags                 = { Name = "hybrid-lab" }
}

resource "aws_subnet" "private" {
  vpc_id     = aws_vpc.main.id
  cidr_block = var.subnet_cidr
  tags       = { Name = "hybrid-lab-private" }
}

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "hybrid-lab-private" }
}

resource "aws_route_table_association" "private" {
  subnet_id      = aws_subnet.private.id
  route_table_id = aws_route_table.private.id
}

resource "aws_vpn_gateway" "vgw" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "hybrid-lab-vgw" }
}

resource "aws_vpn_gateway_route_propagation" "prop" {
  vpn_gateway_id = aws_vpn_gateway.vgw.id
  route_table_id = aws_route_table.private.id
}

resource "aws_customer_gateway" "home" {
  bgp_asn    = 65000
  ip_address = var.home_public_ip
  type       = "ipsec.1"
  tags       = { Name = "home-pfsense" }
}

resource "aws_vpn_connection" "home" {
  vpn_gateway_id      = aws_vpn_gateway.vgw.id
  customer_gateway_id = aws_customer_gateway.home.id
  type                = "ipsec.1"
  static_routes_only  = false # dynamic routing with BGP (no static routes needed)
  tags                = { Name = "home-to-aws" }

  # Tunnel 1 options matched to the pfSense config in the README
  tunnel1_ike_versions                 = ["ikev2"]
  tunnel1_phase1_encryption_algorithms = ["AES256"]
  tunnel1_phase1_integrity_algorithms  = ["SHA2-256"]
  tunnel1_phase1_dh_group_numbers      = [14]
  tunnel1_phase2_encryption_algorithms = ["AES256"]
  tunnel1_phase2_integrity_algorithms  = ["SHA2-256"]
  tunnel1_phase2_dh_group_numbers      = [14]
  tunnel1_startup_action               = "add" # pfSense initiates

  # Pinned so pfSense inside addresses and PSKs survive destroy/apply
  tunnel1_inside_cidr   = var.tunnel1_inside_cidr
  tunnel2_inside_cidr   = var.tunnel2_inside_cidr
  tunnel1_preshared_key = var.tunnel1_psk
  tunnel2_preshared_key = var.tunnel2_psk

  # Tunnel 2: same parameters, for redundancy and failover
  tunnel2_ike_versions                 = ["ikev2"]
  tunnel2_phase1_encryption_algorithms = ["AES256"]
  tunnel2_phase1_integrity_algorithms  = ["SHA2-256"]
  tunnel2_phase1_dh_group_numbers      = [14]
  tunnel2_phase2_encryption_algorithms = ["AES256"]
  tunnel2_phase2_integrity_algorithms  = ["SHA2-256"]
  tunnel2_phase2_dh_group_numbers      = [14]
  tunnel2_startup_action               = "add"
}

resource "aws_security_group" "test" {
  name_prefix = "hybrid-lab-test-"
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "ICMP from on-prem"
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
    cidr_blocks = var.onprem_cidrs
  }

  ingress {
    description = "SSH from on-prem"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = var.onprem_cidrs
  }

  ingress {
    description = "HTTP from on-prem (monitoring probe)"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = var.onprem_cidrs
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

resource "aws_instance" "test" {
  ami                    = data.aws_ssm_parameter.al2023.value
  instance_type          = "t3.micro"
  subnet_id              = aws_subnet.private.id
  private_ip             = var.ec2_private_ip
  vpc_security_group_ids = [aws_security_group.test.id]
  key_name               = aws_key_pair.lab.key_name
  tags                   = { Name = "hybrid-lab-test" }

  # No NAT in this private VPC, so no package downloads: serve a test page with the Python that ships on the AMI
  user_data = <<-EOT
    #!/bin/bash
    mkdir -p /srv/www
    echo "hybrid-lab test EC2" > /srv/www/index.html
    cat > /etc/systemd/system/lab-web.service <<'UNIT'
    [Unit]
    Description=Lab test web page
    After=network.target
    [Service]
    ExecStart=/usr/bin/python3 -m http.server 80 --directory /srv/www
    Restart=always
    [Install]
    WantedBy=multi-user.target
    UNIT
    systemctl daemon-reload
    systemctl enable --now lab-web
  EOT

  # The SSM parameter always points at the newest AMI; do not replace a running test instance for that
  lifecycle {
    ignore_changes = [ami]
  }
}
