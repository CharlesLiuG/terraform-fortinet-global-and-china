output "scaling_group_id" {
  value = alicloud_ess_scaling_group.this.id
}

output "security_group_id" {
  value = alicloud_security_group.this.id
}

output "vswitch_id" {
  value = alicloud_vswitch.this.id
}
