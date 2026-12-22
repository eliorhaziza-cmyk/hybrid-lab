output "ec2_private_ip" {
  description = "Ping this from the Ubuntu VM once the tunnel is up"
  value       = aws_instance.test.private_ip
}

output "tunnel1_aws_ip" {
  description = "pfSense Phase 1 remote gateway"
  value       = aws_vpn_connection.home.tunnel1_address
}

output "tunnel1_aws_inside" {
  description = "AWS inside tunnel IP (pfSense gateway / Phase 2 remote)"
  value       = aws_vpn_connection.home.tunnel1_vgw_inside_address
}

output "tunnel1_cgw_inside" {
  description = "pfSense inside tunnel IP (use with /30)"
  value       = aws_vpn_connection.home.tunnel1_cgw_inside_address
}

output "tunnel1_psk" {
  description = "Pre-shared key. Run: terraform output -raw tunnel1_psk"
  value       = aws_vpn_connection.home.tunnel1_preshared_key
  sensitive   = true
}

output "tunnel2_aws_ip" {
  description = "pfSense Phase 1 remote gateway for tunnel 2"
  value       = aws_vpn_connection.home.tunnel2_address
}

output "tunnel2_aws_inside" {
  description = "AWS inside tunnel IP for tunnel 2 (BGP neighbor)"
  value       = aws_vpn_connection.home.tunnel2_vgw_inside_address
}

output "tunnel2_cgw_inside" {
  description = "pfSense inside tunnel IP for tunnel 2 (use with /30)"
  value       = aws_vpn_connection.home.tunnel2_cgw_inside_address
}

output "tunnel2_psk" {
  description = "Pre-shared key for tunnel 2. Run: terraform output -raw tunnel2_psk"
  value       = aws_vpn_connection.home.tunnel2_preshared_key
  sensitive   = true
}

output "aws_bgp_asn" {
  description = "AWS side BGP ASN (remote AS in FRR)"
  value       = aws_vpn_gateway.vgw.amazon_side_asn
}

output "inbound_resolver_ips" {
  description = "Forward aws_domain to these IPs from pfSense (Domain Override)"
  value       = [for i in aws_route53_resolver_endpoint.inbound.ip_address : i.ip]
}
