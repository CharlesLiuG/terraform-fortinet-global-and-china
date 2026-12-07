# ============================================================
# Outputs
# ============================================================

# --- Cloud WAN ---
output "global_network_id" {
  description = "Global Network ID"
  value       = aws_networkmanager_global_network.this.id
}

output "core_network_id" {
  description = "Core Network ID"
  value       = aws_networkmanager_core_network.this.id
}

# --- FortiGate Management IPs - Region 1 ---
output "fgt_active_mgmt_ip_r1" {
  description = "FortiGate Active Management IP (Region 1)"
  value       = aws_eip.fgt_active_mgmt_r1.public_ip
}

output "fgt_active_public_ip_r1" {
  description = "FortiGate Active Public/NAT IP (Region 1)"
  value       = aws_eip.fgt_active_public_r1.public_ip
}

# --- FortiGate Management IPs - Region 2 ---
output "fgt_active_mgmt_ip_r2" {
  description = "FortiGate Active Management IP (Region 2)"
  value       = aws_eip.fgt_active_mgmt_r2.public_ip
}

output "fgt_active_public_ip_r2" {
  description = "FortiGate Active Public/NAT IP (Region 2)"
  value       = aws_eip.fgt_active_public_r2.public_ip
}

# --- BGP Peering Info ---
output "cloudwan_bgp_peer_r1" {
  description = "Cloud WAN BGP Peer info for Region 1"
  value = {
    active_peer  = try(aws_networkmanager_connect_peer.fgt_active_r1.configuration[0].bgp_configurations[0], null)
    passive_peer = try(aws_networkmanager_connect_peer.fgt_passive_r1.configuration[0].bgp_configurations[0], null)
  }
}

output "cloudwan_bgp_peer_r2" {
  description = "Cloud WAN BGP Peer info for Region 2"
  value = {
    active_peer  = try(aws_networkmanager_connect_peer.fgt_active_r2.configuration[0].bgp_configurations[0], null)
    passive_peer = try(aws_networkmanager_connect_peer.fgt_passive_r2.configuration[0].bgp_configurations[0], null)
  }
}

# --- Test Instance IPs ---
output "test_prod_r1_private_ip" {
  description = "Test instance private IP - Production Region 1"
  value       = aws_instance.test_prod_r1.private_ip
}

output "test_dev_r1_private_ip" {
  description = "Test instance private IP - Development Region 1"
  value       = aws_instance.test_dev_r1.private_ip
}

output "test_prod_r2_private_ip" {
  description = "Test instance private IP - Production Region 2"
  value       = aws_instance.test_prod_r2.private_ip
}

output "test_dev_r2_private_ip" {
  description = "Test instance private IP - Development Region 2"
  value       = aws_instance.test_dev_r2.private_ip
}
