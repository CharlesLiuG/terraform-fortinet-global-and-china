output "gwlb_ips" {
  value = <<-EOF
  # GWLB IPs: <subnet_id> = <ip>
  # ${"\t"}${join(", \n\t", [for k, v in module.security-vpc-gwlb.gwlb_ips : "${k} = ${v}"])}
  EOF
}

output "secvpc-output" {
  value = {
    "vpc_id"  = module.security-vpc.vpc_id
    "subnets" = module.security-vpc.subnets
  }
}

output "subnets" {
  value = local.subnets
}

output "route_tables" {
  value = local.route_tables
}

output "gwlb_endps" {
  value = local.gwlb_endps
}

output "spkvpc_rt" {
  value = local.spkvpc_rt
}

output "tgw_id" {
  description = "Transit Gateway ID. null when enable_tgw = false."
  value       = local.tgw_id
}

output "spk_vpc_created" {
  description = "Spoke VPCs created by the template (create_spk_vpc = true)."
  value = {
    for k, m in module.spk-vpc : k => {
      vpc_id  = m.vpc_id
      igw     = m.igw
      subnets = m.subnets
    }
  }
}

output "test_servers" {
  description = "Test servers: AZ, private IP and EIP."
  value = {
    for k, i in aws_instance.test_server : k => {
      az         = i.availability_zone
      private_ip = i.private_ip
      public_ip  = aws_eip.test_server[k].public_ip
    }
  }
}
