# Stage 3 add-on: hybrid DNS with Route 53 Resolver.
# This folder is a complete stack on its own (Stage 2 plus this file). Do not apply it
# while the stage2-bgp stack still exists; destroy that one first.
# Resolver endpoints bill per ENI-hour, so destroy this stack when the test is done.

data "aws_availability_zones" "available" {
  state = "available"
}

# Resolver endpoints need IPs in at least two subnets (different AZs)
resource "aws_subnet" "private2" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = var.subnet2_cidr
  availability_zone = [for az in data.aws_availability_zones.available.names : az if az != aws_subnet.private.availability_zone][0]
  tags              = { Name = "hybrid-lab-private2" }
}

resource "aws_route_table_association" "private2" {
  subnet_id      = aws_subnet.private2.id
  route_table_id = aws_route_table.private.id
}

# SSH key so you can log in to the test EC2 from the Ubuntu VM
resource "aws_key_pair" "lab" {
  key_name   = "hybrid-lab"
  public_key = var.ssh_public_key
}

resource "aws_security_group" "dns" {
  name_prefix = "hybrid-lab-dns-"
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "DNS (udp) from on-prem and VPC"
    from_port   = 53
    to_port     = 53
    protocol    = "udp"
    cidr_blocks = concat(var.onprem_cidrs, [var.vpc_cidr])
  }

  ingress {
    description = "DNS (tcp) from on-prem and VPC"
    from_port   = 53
    to_port     = 53
    protocol    = "tcp"
    cidr_blocks = concat(var.onprem_cidrs, [var.vpc_cidr])
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# Private zone that exists only inside the VPC (reachable from on-prem via the inbound endpoint)
resource "aws_route53_zone" "aws_private" {
  name = var.aws_domain
  vpc {
    vpc_id = aws_vpc.main.id
  }
}

resource "aws_route53_record" "app" {
  zone_id = aws_route53_zone.aws_private.zone_id
  name    = "app.${var.aws_domain}"
  type    = "A"
  ttl     = 60
  records = [aws_instance.test.private_ip]
}

# On-prem -> AWS: pfSense forwards var.aws_domain to these IPs
resource "aws_route53_resolver_endpoint" "inbound" {
  name               = "hybrid-lab-inbound"
  direction          = "INBOUND"
  security_group_ids = [aws_security_group.dns.id]

  # Fixed IPs so the pfSense domain override for var.aws_domain never needs updating after a rebuild
  ip_address {
    subnet_id = aws_subnet.private.id
    ip        = var.inbound_resolver_ip1
  }
  ip_address {
    subnet_id = aws_subnet.private2.id
    ip        = var.inbound_resolver_ip2
  }
}

# AWS -> on-prem: forwards var.onprem_domain to pfSense Unbound
resource "aws_route53_resolver_endpoint" "outbound" {
  name               = "hybrid-lab-outbound"
  direction          = "OUTBOUND"
  security_group_ids = [aws_security_group.dns.id]

  ip_address {
    subnet_id = aws_subnet.private.id
  }
  ip_address {
    subnet_id = aws_subnet.private2.id
  }
}

resource "aws_route53_resolver_rule" "onprem" {
  name                 = "forward-onprem"
  domain_name          = var.onprem_domain
  rule_type            = "FORWARD"
  resolver_endpoint_id = aws_route53_resolver_endpoint.outbound.id

  target_ip {
    ip   = var.onprem_dns_ip
    port = 53
  }
}

resource "aws_route53_resolver_rule_association" "onprem" {
  resolver_rule_id = aws_route53_resolver_rule.onprem.id
  vpc_id           = aws_vpc.main.id
}
