# fgtvm-autoscale-securties

在 AWS 上用 Terraform 部署 FortiGate-VM 自动扩缩容集群，通过 Gateway Load Balancer(GWLB)透明检查 spoke VPC 的南北向流量，可选通过 Transit Gateway(TGW)检查东西向流量。

当前只有一个模板:`templates/spk_gwlb_asg_fgt_gwlb_igw`。名字表示流量路径:Spoke VPC → GWLB → ASG 里的 FortiGate → GWLB → Internet Gateway。

验证环境(2026-12-07):`ap-southeast-1`(1a/1b),FortiOS 7.6.9,Terraform 1.14,AWS provider 6.x。

## 1. 功能

### 1.1 两个 Auto Scaling 组
| ASG | 默认名 | license | 实例类型(示例) | 台数 |
|---|---|---|---|---|
| BYOL 基线 | `fgt-asg-byol` | BYOL,license 文件放在 `license/` | `c5.xlarge`(VM04) | 固定 `byol_asg_size` 台(min = max = desired) |
| 按需扩容 | `fgt-asg-ondemand` | PAYG,不需要 license | `c5.4xlarge` | 0 到 `ondemand_asg_max_size` 台 |

### 1.2 每台 FortiGate 的网卡
| 端口 | device_index | 子网 | 作用 | 创建方式 |
|---|---|---|---|---|
| port1 | 0 | `fgt_login_<az>` | 管理口。BYOL 绑固定 EIP,按需实例用自动分配的公网 IP。整台设备只有它有默认路由(DHCP,distance 3)。FGSP 会话同步也走这个口 | launch template |
| port2 | 1 | `fgt_internal_<az>` | 业务口，到每个 AZ 的 GWLB 各建一条 GENEVE 隧道(`geneve1`、`geneve2`) | Lambda |
| port3 | 2 | `fgt_sync_<az>` | HA 心跳和配置同步，只有私网地址 | Lambda |

### 1.3 GWLB
- 目标组 `gwlb-tgp-fgt-ip`:GENEVE/6081,`target_type = ip`,健康检查 TCP 80。
- 目标组注册的是 port2 的 IP,由 Lambda 负责注册和注销。ASG 不挂目标组，健康检查类型是 `EC2`。
- `target_failover = rebalance`:一台 FortiGate 被注销或判定不健康后，它上面已有的连接会转给健康的 FortiGate。

### 1.4 Lambda 自动初始化
每个 ASG 有一个 Lambda,由 EventBridge 的实例生命周期事件触发。

实例启动时依次执行:
1. 创建并挂载 port2 和 port3,BYOL 实例给 port1 绑一个空闲的固定 EIP。
2. 登录 FortiGate,确认 admin 密码就是 `fgt_password`。
3. 仅 BYOL:从 S3 分配一个 license 上传，上传后 FortiGate 会重启一次。
4. 上传配置：关掉 port2 和 port3 的默认路由，写回指路由,GENEVE 隧道和到 GWLB 的 `/32` 路由，`user_conf`,FGSP 配置。
5. 在已有的 FortiGate 上追加这台新实例作为 peer。
6. 把 port2 的 IP 注册到 GWLB 目标组。

实例终止时依次执行：从目标组注销 port2,把 license 放回 S3,释放 FGSP 槽位，在其余 FortiGate 上删除这台 peer。如果终止的是配置主，就重新选一台。固定 EIP 只解绑，不释放。

### 1.5 FGSP:会话同步和配置同步
它替代了原来的 `config system auto-scale`。`auto-scale` 只能从主向备同步配置，不同步会话。

| 功能 | 配置 | 走哪个口 |
|---|---|---|
| 配置同步 | `config system ha`,开启 `standalone-config-sync` 和 unicast 心跳(UDP 730)。`unicast-peers` 填对端 port3 的 IP | port3 |
| 会话同步 | `config system standalone-cluster`(UDP 708/703)。`cluster-peer` 填对端 **port1** 的 IP,不设 `session-sync-dev` | port1 |

- 每台实例在 DynamoDB 里占一个槽位 `fgsp_slot_<0-15>`,槽位号就是 `group-member-id`。peer 列表跟着实例增减自动维护，最多 16 台(FGSP 的上限)。
- 配置主的 priority 是 200,其他是 100,开启 `override`。在配置主上改的配置会同步到所有成员。
- `vdom-exception` 里排除了 `router.static`、`system.interface`、`system.standalone-cluster`,所以每台的路由、接口和 peer 配置不会被配置主覆盖。

### 1.6 扩缩容(只作用于按需 ASG)
- CPU 告警看的是 BYOL ASG 的平均 CPU:`cpu_above_50` 触发 `scale_out_3`(加 3 台),`cpu_below_5`(阈值见 tfvars)触发 `scale_in_3`(减 3 台)。冷却时间 300 秒，总数不超过 `ondemand_asg_max_size`。
- `schedule_windows` 定时窗口：窗口开始时执行一次 `scale_out_3`,并暂停缩容告警;窗口结束时恢复缩容告警。

### 1.7 Spoke VPC、测试机和 TGW
- `create_spk_vpc = true`:由模板新建 spoke VPC,包括 GWLBE 子网、pc 子网、IGW 和路由表。`false`:使用已有的 VPC。
- `create_test_servers = true`:在每个新建 spoke VPC 的 pc 子网里放一台带 EIP 的 Ubuntu 测试机。
- `enable_tgw = true`:创建 TGW,东西向流量也经过 FortiGate 检查。

## 2. 使用方法

### 2.1 前提
- Terraform >= 1.3,AWS CLI,具备相应权限的 AWS 凭证。
- 在 AWS 里已经建好 EC2 密钥对，在 `keypair` 里填它的**名字**。
- BYOL 的 `.lic` 文件放在模板目录的 `license/` 下，数量不少于 `byol_asg_size`。

### 2.2 凭证
凭证不写进 tfvars,provider 从环境变量或 profile 读取:
```sh
export AWS_ACCESS_KEY_ID=...
export AWS_SECRET_ACCESS_KEY=...
export AWS_SESSION_TOKEN=...      # 只有临时凭证才需要
```

### 2.3 部署
```sh
cd templates/spk_gwlb_asg_fgt_gwlb_igw
cp terraform.tfvars.txt terraform.tfvars   # 然后修改 terraform.tfvars
terraform init
terraform plan --out=lg.out
terraform apply lg.out
```
- `terraform plan` 和 `apply` 只能在**模板目录**里执行。
- 每次修改 tfvars 或代码后都要重新 plan,不要 apply 旧的 `lg.out`。

### 2.4 主要变量
| 变量 | 说明 |
|---|---|
| `region`、`availability_zones` | AZ 必须属于该 region |
| `vpc_cidr_block` | 安全 VPC 网段。子网按 /24 自动划分 |
| `byol_asg_size`、`instance_type_byol`、`lic_folder_path` | BYOL 基线组 |
| `instance_type_ondemand`、`ondemand_asg_min_size/max_size/desired_capacity` | 按需组。min 要设为 0 才能缩到 0 |
| `fgt_version`、`fgt_password` | FortiOS 版本，以及 admin 密码(Lambda 用它登录) |
| `user_conf` | 追加的 FortiOS CLI 配置,VRF、路由、防火墙策略都要写在这里 |
| `enable_fgt_fgsp`、`fgt_fgsp_password`、`fgt_fgsp_group_name`、`fgt_fgsp_group_id`、`fgt_fgsp_sync_device_index`(=2) | FGSP 相关 |
| `byol_fixed_eip` | 默认 true,给 BYOL 的 port1 绑固定 EIP |
| `intf_security_group` | `login_port`、`internal_port`、`sync_port`(可选)对应的安全组 |
| `scale_policies`、`cloudwatch_alarms`、`schedule_windows` | 扩缩容 |
| `enable_cross_zone_load_balancing` | 设为 true 时，每台 FortiGate 会给所有 AZ 的 GWLB 建隧道 |
| `create_spk_vpc`、`spk_vpc`、`spoke_cidr_list`、`enable_tgw`、`tgw_spk_vpc` | spoke VPC 和 TGW |

`user_conf` 里的隧道名是 `geneve<N>`,N 是该 AZ 按名字排序后的序号，从 1 开始。所以 `ap-southeast-1a` 对应 `geneve1`,`1b` 对应 `geneve2`。

### 2.5 部署后检查
```sh
export AWS_REGION=ap-southeast-1
TG=$(aws elbv2 describe-target-groups --names gwlb-tgp-fgt-ip --query 'TargetGroups[0].TargetGroupArn' --output text)
aws elbv2 describe-target-health --target-group-arn $TG \
  --query 'TargetHealthDescriptions[].[Target.Id,TargetHealth.State]' --output table
aws logs tail /aws/lambda/fgt-asg-lambda_fgt-asg-byol --since 30m \
  | grep -E 'FGSP|GWLB target|Return routes|Upload configuration|Upload license|Could not|Task timed out'
```
在 FortiGate 上执行:
```
get router info routing-table all      # 默认路由走 port1;port2 上有 GWLB 的 /32 路由和回指路由
show system geneve                     # geneve1/geneve2 都建在 port2 上
get system ha status                   # 成员数正确，全部 in-sync,HBDEV 是 port3
show system standalone-cluster         # peerip 是对端 port1 的 IP,没有 session-sync-dev
diagnose sys session sync              # 两边的 recv: create 都在增长
```

### 2.6 故障切换测试(已实测)
1. 在 spoke 测试机上 SSH 到一台外部主机，执行 `while true; do date; sleep 1; done`。
2. 在两台 FortiGate 上都执行 `diagnose sys session filter dst <外部IP>` 和 `diagnose sys session list`,包数在增长的那台就是当前承载流量的。
3. `aws elbv2 deregister-targets --target-group-arn $TG --targets Id=<承载那台的 port2 IP>`
4. 结果:SSH 没有断开,`date` 只停顿了 1 到 2 秒，另一台上同一会话的包数开始增长。
5. 测完把目标注册回去:`aws elbv2 register-targets ...`

### 2.7 扩容测试
```sh
aws cloudwatch disable-alarm-actions --alarm-names cpu_below_5      # 先暂停缩容告警，否则新实例几分钟后就会被缩掉
aws autoscaling set-desired-capacity --auto-scaling-group-name fgt-asg-ondemand --desired-capacity 1
# 等 10 到 15 分钟：目标组里有 3 个 healthy,HA 状态 3 个成员，配置同步、流量都正常
aws autoscaling set-desired-capacity --auto-scaling-group-name fgt-asg-ondemand --desired-capacity 0
aws cloudwatch enable-alarm-actions --alarm-names cpu_below_5
```

## 3. 注意事项

### 网络与 HA
- **HA 心跳口必须单独用一块网卡(port3)。** 心跳口不会进入 VRF 0 的路由表：没有直连路由，也没有默认路由。如果拿管理口或 GENEVE 口做心跳，这个口就不通了。
- **会话同步按路由表从 port1 发出，源地址是 port1 的 IP。** 所以 `cluster-peer` 必须填对端 port1 的 IP。设置 `session-sync-dev` 会让会话同步改走二层，跨 AZ 不通。
- 安全组要放行 FortiGate 之间的 UDP 703、708、730 和 TCP 702。示例里的 `secgrp1` 是全部放行。
- port2 和 port3 都是 `defaultgw disable`。Lambda 会写"其他 AZ 同用途子网 → 本口子网 .1"的回指路由。这些路由在 port2 上生效,port3 是心跳口，写了也不生效，但没有坏处。

### GWLB 与 ASG
- 目标组必须是 `ip` 类型。`instance` 类型只把流量发给实例的主网卡(device_index 0),而主网卡现在是管理口。
- ASG 的健康检查类型是 `EC2`。GWLB 判定某台 FortiGate 不健康时,ASG **不会**替换它，只是流量不再发给它。
- 修改 launch template 后,ASG **不会**替换已经在运行的实例。要逐台执行 `aws autoscaling terminate-instance-in-auto-scaling-group --instance-id <id> --no-should-decrement-desired-capacity`。BYOL 实例要一台一台换，前一台的 license 释放后，新实例才能拿到。
- 把目标组从 `instance` 类型改成 `ip` 类型会重建目标组，在实例被替换完之前，流量是中断的。

### 扩缩容
- 缩容告警看的是 BYOL 的 CPU。BYOL 空闲时这个告警会一直处于 ALARM 状态，每次冷却结束就会再缩一次。所以手工测扩容时要先 `disable-alarm-actions`。
- 定时窗口靠 EventBridge Scheduler 暂停和恢复告警动作。执行 `terraform apply` 可能会把告警恢复成启用状态(`actions_enabled` 的默认值是 true),从而让窗口内的暂停失效。
- 扩出来的按需实例不计入 BYOL 的平均 CPU。流量被分走后,BYOL 的 CPU 会下降，可能触发缩容。

### 管理访问
- BYOL 的 port1 绑固定 EIP,实例替换后地址不变。按需实例的公网 IP 每次启动都会变。
- 从中国大陆直连新加坡的公网 IP,可能出现 SYN 能到达、SYN-ACK 回不来的情况。这时 AWS 侧没有问题，可以挂 VPN,或者通过新加坡的跳板机转发：`ssh -L 8443:<FGT IP>:443 ubuntu@<跳板机>`。
- Lambda 登录失败过多会触发 admin 锁定(默认 60 秒内失败 3 次)。不要在 Lambda 运行的同时反复手工登录。

### 配置同步
- 在**配置主**(priority 200)上改配置，会同步到所有成员。在其他成员上改的会被覆盖，例外是 `vdom-exception` 里列出的对象。
- Fortinet 文档提醒:`standalone-config-sync` 开启时，固件升级会让所有成员一起升级。升级前先关掉它。
- 按需实例(PAYG,16 vCPU)和 BYOL(VM04)的规格不同。在 7.6.9 上实测配置同步和会话同步都正常，升级 FortiOS 后要重新验证。

### 其他
- `*.tf` 和 `*.tfvars` 是 CRLF 换行,Lambda 的 `.py` 是 LF 换行，编辑时保持原样。
- 本目录不是 git 仓库，改之前自己备份。

## 4. 目录结构
```
templates/spk_gwlb_asg_fgt_gwlb_igw/   模板：main.tf、variables.tf、terraform.tfvars.txt(示例)、license/
modules/fortigate/fgt_asg/              ASG、launch template、Lambda(fgt-asg-lambda.py)、DynamoDB、S3、固定 EIP
modules/aws/gwlb/                       GWLB、目标组(ip 类型,target_failover)、GWLB endpoint
modules/aws/vpc、vpc_route_table、tgw、tgw_route_table、nat_gateway
```
