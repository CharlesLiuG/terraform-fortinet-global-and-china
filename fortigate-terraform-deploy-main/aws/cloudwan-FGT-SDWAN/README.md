# AWS Cloud WAN + FortiGate SD-WAN Terraform Deployment

## 架构概述

本项目基于 Fortinet 社区文档，部署 AWS Cloud WAN 与 FortiGate Secure SD-WAN 集成架构，使用 Tunnel-Less（无隧道）BGP 对等技术，实现 100Gbps 带宽的全球网络互联。

```
┌─────────────────────────────────────────────────┐
│           AWS Cloud WAN Core Network             │
│                                                 │
│  Security Segment ←→ Production Segment         │
│  Security Segment ←→ Development Segment        │
└─────────────────────────────────────────────────┘
         │                         │
    ┌────┴────┐              ┌─────┴─────┐
    │ Region 1│              │  Region 2  │
    │(us-west-1)             │(eu-central-1)
    └────┬────┘              └─────┬─────┘
         │                         │
  Security VPC               Security VPC
  ┌──────────────┐          ┌──────────────┐
  │ FGT Active   │          │ FGT Active   │
  │ FGT Passive  │          │ FGT Passive  │
  │ (HA Cluster) │          │ (HA Cluster) │
  └──────────────┘          └──────────────┘
  + Prod VPC                 + Prod VPC
  + Dev VPC                  + Dev VPC
```

## 核心特性

- **Tunnel-Less Connect**: BGP 对等无需 IPSec/GRE 隧道，带宽达 100Gbps
- **多区域部署**: 支持自定义两个 AWS Region
- **FortiGate HA**: Active/Passive 高可用，每区域 2 台
- **灵活 License**: 支持 PAYG、BYOL（license 文件）、FortiFlex（token 激活）
- **自定义网络**: 所有 VPC CIDR 和子网可在 tfvars 中自由配置
- **三段式网络隔离**: Security / Production / Development 分段

## 组件清单

| 组件 | 数量 | 说明 |
|------|------|------|
| Cloud WAN Global Network | 1 | 全球骨干网络 |
| Cloud WAN Core Network | 1 | 含 3 个 Segment |
| Security VPC | 2 | 每区域 1 个 |
| Production VPC | 2 | 每区域 1 个 |
| Development VPC | 2 | 每区域 1 个 |
| FortiGate-VM | 4 | 每区域 Active/Passive |
| Connect Attachment | 2 | Tunnel-Less BGP |
| Connect Peer | 4 | 每台 FGT 1 个 |

## 前置要求

1. AWS CLI 配置完成，具备足够权限
2. Terraform >= 1.5.0
3. FortiGate AMI ID（从 AWS Marketplace 获取，BYOL 或 PAYG 版本）
4. EC2 Key Pair（两个区域各一个）
5. （BYOL）License 文件 或 （FortiFlex）Token

## 使用方法

```bash
# 1. 初始化
cd ~/cloudwan-FGT-SDWAN
terraform init

# 2. 修改配置
vi terraform.tfvars

# 3. 预览部署计划
terraform plan

# 4. 执行部署
terraform apply

# 5. 销毁（如需清理）
terraform destroy
```

## License 配置

### 方式一：PAYG（按需付费，无需 license）

```hcl
fortigate_license_type = "payg"
```

使用 AWS Marketplace 的 PAYG AMI，无需额外 license 文件。

### 方式二：BYOL（上传 license 文件）

```hcl
fortigate_license_type = "byol"
fortigate_license_files = {
  active_r1  = "./licenses/FGT-Active-R1.lic"
  passive_r1 = "./licenses/FGT-Passive-R1.lic"
  active_r2  = "./licenses/FGT-Active-R2.lic"
  passive_r2 = "./licenses/FGT-Passive-R2.lic"
}
```

将 `.lic` 文件放在 `./licenses/` 目录下。

### 方式三：FortiFlex / FlexVM（token 激活）

```hcl
fortigate_license_type = "flex"
fortigate_flex_tokens = {
  active_r1  = "YOUR_TOKEN_HERE"
  passive_r1 = "YOUR_TOKEN_HERE"
  active_r2  = "YOUR_TOKEN_HERE"
  passive_r2 = "YOUR_TOKEN_HERE"
}
```

从 FortiFlex 门户获取 token，FortiGate 启动后会自动注册激活。

## 自定义网络配置

在 `terraform.tfvars` 中修改 `regions` 和 `vpc_config`：

```hcl
# 修改区域
regions = {
  region1 = { region = "ap-southeast-1", azs = [] }
  region2 = { region = "ap-northeast-1", azs = [] }
}

# 修改 VPC 网段
vpc_config = {
  region1 = {
    security_vpc = {
      cidr             = "10.100.0.0/16"
      public_subnets   = ["10.100.0.0/24", "10.100.1.0/24"]
      private_subnets  = ["10.100.2.0/24", "10.100.3.0/24"]
      mgmt_subnets     = ["10.100.4.0/24", "10.100.5.0/24"]
      core_subnets     = ["10.100.6.0/24", "10.100.7.0/24"]
    }
    prod_vpc = {
      cidr            = "10.200.0.0/16"
      private_subnet  = "10.200.0.0/24"
      core_subnet     = "10.200.1.0/24"
    }
    dev_vpc = {
      cidr            = "10.201.0.0/16"
      private_subnet  = "10.201.0.0/24"
      core_subnet     = "10.201.1.0/24"
    }
  }
  # region2 同理...
}
```

## FortiGate 接口说明

| 接口 | 用途 | 子网 |
|------|------|------|
| port1 | 管理口（SSH/HTTPS/FGFM） | mgmt_subnets |
| port2 | 公网口（出站 NAT，挂 EIP） | public_subnets |
| port3 | 内网口（BGP Peering with Cloud WAN） | private_subnets |

## 文件说明

| 文件 | 内容 |
|------|------|
| `providers.tf` | AWS provider 配置（双区域） |
| `variables.tf` | 所有变量定义（含 license、网络、region） |
| `cloud_wan.tf` | Cloud WAN Global/Core Network + Policy |
| `cloud_wan_attachments.tf` | VPC Attachments + Tunnel-Less Connect + BGP Peers |
| `vpc_security.tf` | Security VPCs（双区域） |
| `vpc_workloads.tf` | Production + Development VPCs（双区域） |
| `fortigate.tf` | FortiGate-VM 实例 + ENI + EIP + License |
| `templates/fgt_config.tftpl` | FortiGate bootstrap 配置模板 |
| `outputs.tf` | 输出（管理 IP、BGP 信息等） |
| `terraform.tfvars` | 用户配置文件（需要填写） |

## 部署后验证

1. 通过 Management EIP 登录 FortiGate：`https://<mgmt-ip>`
2. 验证 BGP 对等状态：
   ```
   get router info bgp summary
   ```
3. 验证路由表：
   ```
   get router info routing-table all
   ```
4. 从 Production/Development VPC 测试互联网连通性
5. 在 Cloud WAN 控制台查看 Segment 路由表

## 注意事项

- FortiGate AMI 需从 AWS Marketplace 订阅
- Cloud WAN 创建需要 15-20 分钟
- `admin_cidr` 建议限制为管理员 IP，避免暴露管理接口
- HA 自动切换需额外配置 IAM Role（本脚本未包含自动 failover）
- 部署完成后建议在 FortiGate 上配置 SD-WAN 连接远程分支

## 参考文档

- [AWS Cloud WAN + Fortinet SD-WAN 技术文档](https://community.fortinet.com/fortigate-3/technical-tip-aws-cloud-wan-unleashed-with-fortinet-sd-wan-147763)
- [AWS Cloud WAN 概念](https://docs.aws.amazon.com/network-manager/latest/cloudwan/cloudwan-concepts.html)
- [FortiGate-VM AWS 部署指南](https://docs.fortinet.com/document/fortigate-public-cloud/7.4.0/aws-administration-guide/)
