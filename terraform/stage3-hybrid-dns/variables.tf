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

# ---- Stage 3: hybrid DNS ----
variable "subnet2_cidr" {
  description = "Second private subnet (different AZ) required by the Resolver endpoints"
  type        = string
  default     = "10.20.2.0/24"
}

variable "aws_domain" {
  description = "Private zone served from AWS, resolved from on-prem"
  type        = string
  default     = "aws.lab.internal"
}

variable "onprem_domain" {
  description = "Zone served by pfSense Unbound, resolved from AWS"
  type        = string
  default     = "onprem.lab.internal"
}

variable "onprem_dns_ip" {
  description = "pfSense LAN address running Unbound"
  type        = string
  default     = "10.10.1.1"
}

variable "ssh_public_key" {
  description = "SSH public key (contents of ~/.ssh/id_ed25519.pub on the Ubuntu VM) to log in to the test EC2"
  type        = string
}
