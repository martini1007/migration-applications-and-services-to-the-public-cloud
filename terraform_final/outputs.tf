output "public_ip" {
  description = "Publiczny adres IP instancji (pusty dla prywatnej bez EIP)"
  value       = var.enable_eip ? aws_eip.eip[0].public_ip : aws_instance.vm.public_ip
}

output "public_dns" {
  description = "Publiczny DNS instancji (pusty dla prywatnej bez EIP)"
  value       = aws_instance.vm.public_dns
}

output "ssh_command" {
  description = "Gotowa komenda SSH (zakłada ~/.ssh/id_ed25519) — używaj Tailscale IP lub SSM"
  value       = "ssh -i ~/.ssh/id_ed25519 ubuntu@${var.enable_eip ? aws_eip.eip[0].public_ip : aws_instance.vm.public_ip}"
}

output "tailscale_hint" {
  description = "Podpowiedź dotycząca dostępu przez Tailscale"
  value       = "Po starcie: Tailscale Admin → Machines → ${var.tailscale_hostname}; użyj IP 100.x lub MagicDNS: ${var.tailscale_hostname}.tailscale.net"
}

output "iam_role_name" {
  value       = aws_iam_role.ec2_role.name
  description = "Nazwa roli przypiętej do profilu instancji"
}

output "iam_instance_profile" {
  value       = aws_iam_instance_profile.ec2_profile.name
  description = "Profil instancji EC2"
}

output "instance_id" {
  description = "ID utworzonej instancji"
  value       = aws_instance.vm.id
}

output "private_ip" {
  description = "Prywatny adres IP"
  value       = aws_instance.vm.private_ip
}

output "tailscale_hostname" {
  description = "Nazwa hosta w Tailscale"
  value       = var.tailscale_hostname
}

