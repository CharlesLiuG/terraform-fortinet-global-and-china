variable "region" {
  description = "部署地域"
  type        = string
  default     = "cn-hangzhou"
}

variable "vpc_cidr" {
  type    = string
  default = "172.16.0.0/16"
}

variable "vsw_cidr" {
  type    = string
  default = "172.16.0.0/24"
}

variable "instance_type" {
  description = "FortiGate 实例规格"
  type        = string
  default     = "ecs.c7.large"
}

variable "fgt_image_id" {
  description = "FortiGate 云市场镜像 ID（必填）"
  type        = string
}

variable "key_pair_name" {
  description = "（可选）ECS 密钥对名"
  type        = string
  default     = null
}

variable "login_password" {
  description = "（可选）ECS 登录密码（与 key_pair 二选一）"
  type        = string
  default     = null
  sensitive   = true
}

variable "adminsport" {
  description = "FortiGate Web 管理端口"
  type        = number
  default     = 8443
}

variable "license_type" {
  description = "FortiGate 许可类型：byol 或 payg"
  type        = string
  default     = "payg"
}

variable "license_file_path" {
  description = "BYOL 时本地 license 文件路径"
  type        = string
  default     = ""
}

variable "min_size" {
  type    = number
  default = 2
}

variable "max_size" {
  type    = number
  default = 5
}

variable "desired_capacity" {
  type    = number
  default = 2
}
