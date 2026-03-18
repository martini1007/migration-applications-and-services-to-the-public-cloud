variable "project" {
  description = "Prefix/nazwa projektu do tagów i nazw zasobów"
  type        = string
  default     = "jupyter"
}

variable "region" {
  description = "Region AWS"
  type        = string
  default     = "eu-central-1"
}
variable "availability_zone" {
  type        = string
  description = "Availability Zone, w której będą EC2 i EBS"
  default     = "eu-central-1a"
}

variable "instance_type" {
  description = "Typ instancji EC2"
  type        = string
  default     = "t3.large"
}

variable "use_spot" {
  description = "Czy użyć instancji Spot"
  type        = bool
  default     = false
}

variable "enable_eip" {
  description = "Czy przypiąć Elastic IP (stabilny adres) — dla prywatnej maszyny ustaw false"
  type        = bool
  default     = false
}

variable "root_volume_size" {
  description = "Rozmiar wolumenu root EBS (GiB)"
  type        = number
  default     = 30
  validation {
    condition     = var.root_volume_size >= 20
    error_message = "Zalecane minimum to 20 GiB."
  }
}

variable "public_key" {
  description = "Klucz publiczny SSH (ssh-ed25519/ssh-rsa ...)"
  type        = string
}

variable "allowed_ssh_cidr" {
  description = "CIDR z którego wpuszczamy SSH (np. 1.2.3.4/32)"
  type        = string
  default     = "0.0.0.0/32"
}

variable "open_http_ports" {
  description = "Otwórz 80/443 dla 0.0.0.0/0 (np. pod Nginx Proxy Manager)"
  type        = bool
  default     = false
}

variable "extra_tcp_ports" {
  description = "Dodatkowe porty TCP do otwarcia (np. [8000, 9000])"
  type        = list(number)
  default     = [8000, 9000]
}

variable "private_cidr" {
  description = "CIDR prywatnej podsieci w default VPC"
  type        = string
  default     = "10.0.101.0/24"
}

variable "create_nat_gateway" {
  description = "Utwórz NAT GW dla ruchu z prywatnej podsieci do Internetu"
  type        = bool
  default     = true
}

variable "tailscale_authkey" {
  description = "Tailscale auth key (zalecany nie-ephemeral, z tagami)"
  type        = string
  sensitive   = true
}

variable "tailscale_hostname" {
  description = "Nazwa hosta widoczna w Tailscale (MagicDNS)"
  type        = string
  default     = "aws-jupyter"
}

variable "tailscale_tags" {
  description = "Lista tagów Tailscale (np. [\"tag:server\",\"tag:dev\"])"
  type        = list(string)
  default     = ["tag:server"]
}

variable "tailscale_state_s3_bucket" {
  description = "Bucket S3 do przechowywania /var/lib/tailscale/tailscaled.state"
  type        = string
  default     = ""
}

variable "tailscale_state_s3_key" {
  description = "Klucz w S3 dla pliku stanu, np. tailscale/state.json"
  type        = string
  default     = ""
}
