variable "region" {
  description = "AWS region"
  type        = string
  default     = "eu-central-1"
}

variable "home_public_ip" {
  description = "Public IP of your home router (curl ifconfig.me). Used as the Customer Gateway."
  type        = string
}

variable "onprem_cidrs" {
  description = "On-prem LAN CIDRs behind pfSense"
  type        = list(string)
  default     = ["10.10.1.0/24", "10.10.2.0/24"]
}

variable "vpc_cidr" {
  type    = string
  default = "10.20.0.0/16"
}

variable "subnet_cidr" {
  type    = string
  default = "10.20.1.0/24"
}

variable "tunnel1_inside_cidr" {
  description = "Fixed /30 inside tunnel 1 (169.254.x.x). AWS side = .1, pfSense side = .2"
  type        = string
  default     = "169.254.10.0/30"
}

variable "tunnel2_inside_cidr" {
  description = "Fixed /30 inside tunnel 2 (169.254.x.x). AWS side = .1, pfSense side = .2"
  type        = string
  default     = "169.254.11.0/30"
}

variable "tunnel1_psk" {
  description = "Pre-shared key for tunnel 1 (8-64 chars, letters/digits/._ , not starting with 0)"
  type        = string
  sensitive   = true
}

variable "tunnel2_psk" {
  description = "Pre-shared key for tunnel 2"
  type        = string
  sensitive   = true
}

variable "ec2_private_ip" {
  description = "Fixed private IP for the test EC2 instance (inside subnet_cidr) so it does not change on every rebuild"
  type        = string
  default     = "10.20.1.50"
}
