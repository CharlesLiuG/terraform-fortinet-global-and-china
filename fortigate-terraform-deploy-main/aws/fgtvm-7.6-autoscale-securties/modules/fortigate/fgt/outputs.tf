output "fgt_instance" {
  value = aws_instance.fgt
}

output "fgt_public_ips" {
  value = { for k, v in aws_eip.fgt_eips : k => v.public_ip }
}

output "fgt_private_ips" {
  value = { for k, v in aws_network_interface.fgt_intfs : k => v.private_ip }
}

