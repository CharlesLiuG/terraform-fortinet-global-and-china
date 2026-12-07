# 随机名后缀
resource "random_string" "suffix" {
  length  = 5
  upper   = false
  special = false
}

locals {
  name = "fgt-asg-${random_string.suffix.result}"
}

# ========== 基础网络 ==========
data "alicloud_zones" "default" {
  available_resource_creation = "VSwitch"
}

resource "alicloud_vpc" "this" {
  vpc_name   = "${local.name}-vpc"
  cidr_block = var.vpc_cidr
}

resource "alicloud_vswitch" "this" {
  vpc_id       = alicloud_vpc.this.id
  cidr_block   = var.vsw_cidr
  zone_id      = data.alicloud_zones.default.zones[0].id
  vswitch_name = "${local.name}-vsw"
}

# 仅示例开放管理端口（请按需收敛源地址）
resource "alicloud_security_group" "this" {
  name   = "${local.name}-sg"
  vpc_id = alicloud_vpc.this.id
}

resource "alicloud_security_group_rule" "in_https" {
  type              = "ingress"
  ip_protocol       = "tcp"
  port_range        = "${var.adminsport}/${var.adminsport}"
  priority          = 1
  policy            = "accept"
  cidr_ip           = "0.0.0.0/0"
  security_group_id = alicloud_security_group.this.id
}

resource "alicloud_security_group_rule" "in_ssh" {
  type              = "ingress"
  ip_protocol       = "tcp"
  port_range        = "22/22"
  priority          = 2
  policy            = "accept"
  cidr_ip           = "0.0.0.0/0"
  security_group_id = alicloud_security_group.this.id
}

resource "alicloud_security_group_rule" "all_egress" {
  type              = "egress"
  ip_protocol       = "all"
  port_range        = "-1/-1"
  policy            = "accept"
  security_group_id = alicloud_security_group.this.id
  cidr_ip           = "0.0.0.0/0"
}

# ========== FortiGate 引导配置（User Data） ==========
# 这里直接使用你上传的 fgtconfig.conf 模板（含 BYOL 附件分段的 MIME），变量：adminsport、type、license_file
# 见你提供文件的结构：multipart/mixed + text/x-shellscript + 可选 license 附件。:contentReference[oaicite:2]{index=2}
data "template_file" "setupfgt" {
  template = file("${path.module}/fgtconfig.conf")
  vars = {
    adminsport   = var.adminsport
    type         = var.license_type
    license_file = var.license_file_path
  }
}

# ========== 伸缩组 & 伸缩配置 ==========
resource "alicloud_ess_scaling_group" "this" {
  scaling_group_name = local.name
  min_size           = var.min_size
  max_size           = var.max_size
  desired_capacity   = var.desired_capacity
  default_cooldown   = 120
  vswitch_ids        = [alicloud_vswitch.this.id]

  # 缩容优先移除“最新实例”，满足“低负载时关闭新增 FortiGate”的需求
  removal_policies = ["NewestInstance", "OldestInstance"]
}

resource "alicloud_ess_scaling_configuration" "this" {
  scaling_group_id           = alicloud_ess_scaling_group.this.id
  image_id                   = var.fgt_image_id
  instance_type              = var.instance_type
  security_group_id          = alicloud_security_group.this.id
  internet_max_bandwidth_out = 10
  system_disk_category       = "cloud_efficiency"
  system_disk_size           = 40
  force_delete               = true

  # 登录方式二选一
  key_pair_name  = var.key_pair_name
  password       = var.login_password

  # FortiGate 引导配置（小于 16KB 为宜）
  user_data = data.template_file.setupfgt.rendered
}

# ========== 伸缩规则（扩容 +1 / 缩容 -1） ==========
resource "alicloud_ess_scaling_rule" "scale_out_plus1" {
  scaling_group_id = alicloud_ess_scaling_group.this.id
  scaling_rule_name = "${local.name}-scaleout"
  adjustment_type   = "QuantityChangeInCapacity"
  adjustment_value  = 1
  cooldown          = 120
  estimated_instance_warmup = 120
}

resource "alicloud_ess_scaling_rule" "scale_in_minus1" {
  scaling_group_id = alicloud_ess_scaling_group.this.id
  scaling_rule_name = "${local.name}-scalein"
  adjustment_type   = "QuantityChangeInCapacity"
  adjustment_value  = -1
  cooldown          = 120
}

# ========== 告警触发（CPU ≥/＜ 50%，持续 2 分钟） ==========
# ESS 告警绑定伸缩组并下挂伸缩规则（指标：CpuUtilization，统计周期可选 60/120/300/900 秒；evaluation_count 为触发次数）:contentReference[oaicite:3]{index=3}

# 扩容：CPU >= 50%，周期 60s，连续 2 次 => 2 分钟
resource "alicloud_ess_alarm" "cpu_high_scale_out" {
  name             = "${local.name}-cpu-high"
  scaling_group_id = alicloud_ess_scaling_group.this.id
  metric_type      = "system"
  metric_name      = "CpuUtilization"
  period           = 60
  statistics       = "Average"
  threshold        = 50
  comparison_operator = ">="
  evaluation_count = 2

  # 告警动作：调用扩容规则的 ARI
  alarm_actions = [alicloud_ess_scaling_rule.scale_out_plus1.ari]
}

# 缩容：CPU < 50%，周期 60s，连续 2 次 => 2 分钟
resource "alicloud_ess_alarm" "cpu_low_scale_in" {
  name             = "${local.name}-cpu-low"
  scaling_group_id = alicloud_ess_scaling_group.this.id
  metric_type      = "system"
  metric_name      = "CpuUtilization"
  period           = 60
  statistics       = "Average"
  threshold        = 50
  comparison_operator = "<"
  evaluation_count = 2

  # 告警动作：调用缩容规则的 ARI
  alarm_actions = [alicloud_ess_scaling_rule.scale_in_minus1.ari]
}
