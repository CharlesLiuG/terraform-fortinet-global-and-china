provider "aws" {
  # Credentials come from env vars AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY (/ AWS_SESSION_TOKEN)
  region = var.region
}

locals {
  # Security VPC subnets
  # fgt_login_/fgt_internal_/fgt_sync_ are always created. tgw_attachment_/gwlbe_ are only created when enable_tgw = true.
  # TGW subnets are allocated AFTER all base subnets, so the CIDRs of the base subnets never change when the switch is toggled.
  # fgt_sync_ (FGSP heartbeat/session sync, port3) is allocated after the slots reserved for the TGW subnets,
  # so adding it does not move any existing subnet.
  base_ip        = split(".", element(split("/", var.vpc_cidr_block), 0))
  base_netmask   = tonumber(element(split("/", var.vpc_cidr_block), 1))
  step_num       = local.base_netmask <= 19 ? 1 : 16
  subnet_netmask = local.step_num == 1 ? 24 : 28
  base_prefixs   = ["fgt_login_", "fgt_internal_"]
  tgw_prefixs    = var.enable_tgw ? ["tgw_attachment_", "gwlbe_"] : []
  az_count       = length(var.availability_zones)
  subnet_defs = merge(
    {
      for p in setproduct(range(local.az_count), range(length(local.base_prefixs))) :
      "${local.base_prefixs[p[1]]}${var.availability_zones[p[0]]}" => {
        idx = p[0] * length(local.base_prefixs) + p[1]
        az  = var.availability_zones[p[0]]
      }
    },
    {
      for p in setproduct(range(local.az_count), range(length(local.tgw_prefixs))) :
      "${local.tgw_prefixs[p[1]]}${var.availability_zones[p[0]]}" => {
        idx = local.az_count * length(local.base_prefixs) + p[0] * length(local.tgw_prefixs) + p[1]
        az  = var.availability_zones[p[0]]
      }
    },
    {
      for i, az in var.availability_zones : "fgt_sync_${az}" => {
        idx = local.az_count * length(local.base_prefixs) + local.az_count * 2 + i
        az  = az
      }
    }
  )
  subnets = var.subnets != {} ? var.subnets : {
    for k, v in local.subnet_defs : k => {
      cidr_block        = "${local.base_ip[0]}.${local.base_ip[1]}.%{if local.step_num == 1}${tostring(tonumber(local.base_ip[2]) + v.idx)}%{else}${local.base_ip[2]}%{endif}.%{if local.step_num != 1}${tostring(tonumber(local.base_ip[3]) + v.idx * 16)}%{else}${local.base_ip[2]}%{endif}/${local.subnet_netmask}"
      availability_zone = v.az
    }
  }

  # Transit Gateway ID (null when enable_tgw = false)
  tgw_id = one(module.transit-gw[*].tgw.id)

  # Security VPC route table
  route_tables = {
    "secvpc" = merge(
      {
        fgt_login = {
          routes = {
            local_pc = {
              destination_cidr_block = "0.0.0.0/0"
              gateway_id             = module.security-vpc.igw
            }
          },
          rt_association_subnets = [for k, v in module.security-vpc.subnets : v if startswith(k, "fgt_login_")]
        }
      },
      # TGW mode: GWLBE subnets send return traffic for spoke CIDRs back to the TGW
      {
        for n in(var.enable_tgw ? ["gwlbe"] : []) : n => {
          routes = {
            for spk_cidr in local.all_spoke_cidrs : "to_${spk_cidr}" => {
              destination_cidr_block = spk_cidr
              transit_gateway_id     = local.tgw_id
            }
          },
          rt_association_subnets = [for k, v in local.subnets : module.security-vpc.subnets[k] if startswith(k, "gwlbe_")]
        }
      },
      # TGW mode: TGW attachment subnets send all traffic to the GWLBE in the same AZ
      {
        for az in(var.enable_tgw ? var.availability_zones : []) : "tgw_attachment_${az}" => {
          routes = {
            to_gwlb = {
              destination_cidr_block = "0.0.0.0/0"
              vpc_endpoint_id        = [for k, v in local.subnets : module.security-vpc-gwlb.gwlb_endps[k] if startswith(k, "gwlbe_") && v["availability_zone"] == az][0]
            }
          },
          rt_association_subnets = [for k, v in local.subnets : module.security-vpc.subnets[k] if startswith(k, "tgw_attachment_") && v["availability_zone"] == az]
        }
      }
    )
  }

  # Gateway Load Balancer Endpoints: spoke VPC endpoints (GWLBE mode) + security VPC endpoints (TGW mode)
  gwlb_endps = merge(
    # Existing spoke VPC (create_spk_vpc = false): one endpoint per subnet in gwlbe_subnet_ids
    merge([
      for vpc_name, vpc_value in local.spk_vpc_existing : {
        for subnet_id in vpc_value.gwlbe_subnet_ids : "gwlbe-${subnet_id}" => {
          vpc_id    = "${vpc_value.vpc_id}"
          subnet_id = "${subnet_id}"
        }
      }
    ]...),
    # New spoke VPC (create_spk_vpc = true): one endpoint per AZ, keyed by name so keys are known at plan time
    merge([
      for vpc_name, v in local.spk_vpc_new : {
        for az in v.azs : "gwlbe-${vpc_name}-${az}" => {
          vpc_id    = module.spk-vpc[vpc_name].vpc_id
          subnet_id = module.spk-vpc[vpc_name].subnets["${vpc_name}-gwlbe-${az}"]
        }
      }
    ]...),
    {
      for k, v in local.subnets : k => {
        vpc_id    = module.security-vpc.vpc_id
        subnet_id = module.security-vpc.subnets[k]
      } if var.enable_tgw && startswith(k, "gwlbe_")
    }
  )
}

# Spoke VPC mode (switch: create_spk_vpc)
#   false : use existing spoke VPCs. spk_vpc entries use vpc_id / gwlbe_subnet_ids / route_tables.
#   true  : create spoke VPCs. spk_vpc entries use vpc_cidr_block / availability_zones (optional).
#           Per AZ the template creates subnet <vpc>-gwlbe-<az> (GWLB endpoint) and <vpc>-pc-<az> (workload),
#           an IGW, and the ingress/egress route tables that steer traffic through the GWLB endpoints.
locals {
  spk_vpc_existing = { for k, v in var.spk_vpc : k => v if !var.create_spk_vpc }
  spk_vpc_new = {
    for vpc_name, v in var.spk_vpc : vpc_name => {
      cidr = v.vpc_cidr_block
      azs  = lookup(v, "availability_zones", var.availability_zones)
      # /24 subnets when the VPC prefix is /20 or shorter, otherwise split the VPC into 16 parts
      newbits = tonumber(split("/", v.vpc_cidr_block)[1]) <= 20 ? 24 - tonumber(split("/", v.vpc_cidr_block)[1]) : 4
    } if var.create_spk_vpc
  }
  spk_vpc_new_subnets = {
    for vpc_name, v in local.spk_vpc_new : vpc_name => merge(
      { for i, az in v.azs : "${vpc_name}-gwlbe-${az}" => {
        cidr_block        = cidrsubnet(v.cidr, v.newbits, i)
        availability_zone = az
      } },
      { for i, az in v.azs : "${vpc_name}-pc-${az}" => {
        cidr_block        = cidrsubnet(v.cidr, v.newbits, i + length(v.azs))
        availability_zone = az
      } },
      # TGW attachment subnets, only when enable_tgw = true. Allocated after gwlbe/pc so their CIDRs never move.
      { for i, az in(var.enable_tgw ? v.azs : []) : "${vpc_name}-tgw-${az}" => {
        cidr_block        = cidrsubnet(v.cidr, v.newbits, i + 2 * length(v.azs))
        availability_zone = az
      } }
    )
  }
  # All spoke CIDRs: user list + spoke VPCs created by the template
  all_spoke_cidrs = distinct(concat(var.spoke_cidr_list, [for k, v in local.spk_vpc_new : v.cidr]))
}

module "spk-vpc" {
  source   = "../../modules/aws/vpc"
  for_each = local.spk_vpc_new

  vpc_name       = each.key
  vpc_cidr_block = each.value.cidr
  igw_name       = "${each.key}-igw"
  subnets        = local.spk_vpc_new_subnets[each.key]

  tags = {
    general = merge(
      var.general_tags,
      {
        created_from = "Terraform"
      }
    )
  }
}

# Create security VPC including subnets, IGW, and security groups
module "security-vpc" {
  source = "../../modules/aws/vpc"

  existing_vpc    = var.existing_security_vpc
  vpc_name        = var.vpc_name
  igw_name        = var.igw_name
  security_groups = var.security_groups
  vpc_cidr_block  = var.vpc_cidr_block
  subnets         = local.subnets

  tags = {
    general = merge(
      var.general_tags,
      {
        created_from = "Terraform"
      }
    ),
    vpc = {
      test_tag = "tgw-test-tag"
    }
  }
}

# Create VPC route tables
module "security_route_table" {
  source = "../../modules/aws/vpc_route_table"

  for_each                = lookup(local.route_tables, "secvpc", {})
  vpc_id                  = module.security-vpc.vpc_id
  rt_name                 = each.key
  routes                  = lookup(each.value, "routes", {})
  rt_association_subnets  = lookup(each.value, "rt_association_subnets", [])
  rt_association_gateways = lookup(each.value, "rt_association_gateways", [])
  depends_on = [
    module.security-vpc
  ]
}

# ---------------------------------------------------------------------------
# Transit Gateway mode (enable_tgw = true). All resources below are skipped when false.
# Traffic path: Spoke VPC -> TGW -> TGW attachment subnet -> GWLBE -> GWLB -> FortiGate -> GWLBE -> TGW -> Spoke VPC
# ---------------------------------------------------------------------------
module "transit-gw" {
  source = "../../modules/aws/tgw"
  count  = var.enable_tgw ? 1 : 0

  tgw_name        = var.tgw_name
  tgw_description = var.tgw_description
  # No default route table: association/propagation are explicit (see tgw_rt_spoke / tgw_rt_secvpc),
  # otherwise spoke CIDRs propagate into one shared table and spoke-to-spoke traffic bypasses the FortiGate.
  default_route_table_association = "disable"
  default_route_table_propagation = "disable"
  tgw_attachments = {
    security_vpc = merge(
      {
        subnet_ids = [for k, v in module.security-vpc.subnets : v if startswith(k, "tgw_attachment_")]
        vpc_id     = module.security-vpc.vpc_id
        # Keeps both directions of a flow in the same AZ (symmetric path through the same FortiGate)
        appliance_mode_support = "enable"
      },
      var.security_vpc_tgw_attachments,
      {
        transit_gateway_default_route_table_association = false
        transit_gateway_default_route_table_propagation = false
      }
    )
  }
  tags = {
    general = merge(
      var.general_tags,
      {
        "custom_category" = "transit gateway for FGT ASG"
      }
    )
  }
  depends_on = [
    module.security-vpc
  ]
}

# TGW route tables (east-west inspection)
#   tgw_rt_spoke  : associated with every spoke attachment. Only 0.0.0.0/0 -> security VPC, so spoke-to-spoke
#                   traffic always goes to the FortiGate first. Spoke CIDRs are NOT propagated here.
#   tgw_rt_secvpc : associated with the security VPC attachment. Spoke CIDRs are propagated here, so traffic
#                   inspected by the FortiGate is forwarded to the destination spoke VPC.
# Path: Spoke A -> TGW (tgw_rt_spoke) -> secvpc tgw_attachment_ subnet -> GWLBE -> GWLB -> FortiGate
#       -> GWLBE -> gwlbe RT (spoke CIDR -> TGW) -> TGW (tgw_rt_secvpc) -> Spoke B
locals {
  tgw_spoke_attachments = var.enable_tgw ? merge(
    { for k, m in module.spoke_vpc_tgw_attachment : "existing-${k}" => m.tgw_attachments["spk_vpc"] },
    { for k, m in module.spk_vpc_new_tgw_attachment : "new-${k}" => m.tgw_attachments[k] }
  ) : {}
}

resource "aws_ec2_transit_gateway_route_table" "spoke" {
  count              = var.enable_tgw ? 1 : 0
  transit_gateway_id = local.tgw_id
  tags               = merge(var.general_tags, { Name = "tgw_rt_spoke" })
}

resource "aws_ec2_transit_gateway_route_table" "secvpc" {
  count              = var.enable_tgw ? 1 : 0
  transit_gateway_id = local.tgw_id
  tags               = merge(var.general_tags, { Name = "tgw_rt_secvpc" })
}

resource "aws_ec2_transit_gateway_route" "spoke_to_secvpc" {
  count                          = var.enable_tgw ? 1 : 0
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spoke[0].id
  destination_cidr_block         = "0.0.0.0/0"
  transit_gateway_attachment_id  = module.transit-gw[0].tgw_attachments["security_vpc"]
}

resource "aws_ec2_transit_gateway_route_table_association" "secvpc" {
  count                          = var.enable_tgw ? 1 : 0
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.secvpc[0].id
  transit_gateway_attachment_id  = module.transit-gw[0].tgw_attachments["security_vpc"]
}

# Keys come from variables (known at plan time); values are attachment IDs
resource "aws_ec2_transit_gateway_route_table_association" "spoke" {
  for_each                       = var.enable_tgw ? toset(concat([for k, v in var.tgw_spk_vpc : "existing-${k}"], [for k, v in local.spk_vpc_new : "new-${k}"])) : toset([])
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spoke[0].id
  transit_gateway_attachment_id  = local.tgw_spoke_attachments[each.key]
}

resource "aws_ec2_transit_gateway_route_table_propagation" "spoke_to_secvpc_rt" {
  for_each                       = var.enable_tgw ? toset(concat([for k, v in var.tgw_spk_vpc : "existing-${k}"], [for k, v in local.spk_vpc_new : "new-${k}"])) : toset([])
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.secvpc[0].id
  transit_gateway_attachment_id  = local.tgw_spoke_attachments[each.key]
}

# TGW attachment under each spoke VPC
module "spoke_vpc_tgw_attachment" {
  source = "../../modules/aws/tgw"

  for_each = var.enable_tgw ? var.tgw_spk_vpc : {}
  existing_tgw = {
    id = local.tgw_id
  }
  tgw_attachments = {
    spk_vpc = {
      subnet_ids                                      = each.value["subnet_ids"]
      vpc_id                                          = each.value["vpc_id"]
      transit_gateway_default_route_table_association = false
      transit_gateway_default_route_table_propagation = false
    }
  }
  tags = {
    general = merge(
      var.general_tags,
      {
        "custom_category" = "transit gateway for customer spoke vpc"
      }
    )
  }
  depends_on = [
    module.transit-gw
  ]
}

# TGW attachment of the spoke VPCs created by the template (create_spk_vpc = true, enable_tgw = true)
module "spk_vpc_new_tgw_attachment" {
  source = "../../modules/aws/tgw"

  for_each = var.enable_tgw ? local.spk_vpc_new : {}
  existing_tgw = {
    id = local.tgw_id
  }
  tgw_attachments = {
    (each.key) = {
      subnet_ids                                      = [for az in each.value.azs : module.spk-vpc[each.key].subnets["${each.key}-tgw-${az}"]]
      vpc_id                                          = module.spk-vpc[each.key].vpc_id
      transit_gateway_default_route_table_association = false
      transit_gateway_default_route_table_propagation = false
    }
  }
  tags = {
    general = var.general_tags
  }
  depends_on = [
    module.transit-gw
  ]
}

# Spoke VPC route table: 0.0.0.0/0 -> TGW
module "tgw_spkvpc_rt" {
  source = "../../modules/aws/vpc_route_table"

  for_each = var.enable_tgw ? var.tgw_spk_vpc : {}
  vpc_id   = each.value["vpc_id"]
  rt_name  = lookup(each.value, "route_table_name", "spkvpc-to-tgwa-${each.key}")
  routes = {
    to_tgw = {
      destination_cidr_block = "0.0.0.0/0"
      transit_gateway_id     = local.tgw_id
    }
  }
  rt_association_subnets = each.value["subnet_ids"]
  depends_on = [
    module.transit-gw
  ]
}

# FortiGate network interfaces (same for both ASGs)
#   port1 (device_index 0): management, public IP, default route. Created by the launch template.
#   port2 (device_index 1): data, GENEVE to GWLB. Its IP is registered in the GWLB target group (type ip) by the Lambda.
#   port3 (device_index 2): FGSP heartbeat + session sync, private only.
locals {
  fgt_network_interfaces = {
    mgmt = {
      device_index      = 0
      subnet_id_map     = { for k, v in local.subnets : v["availability_zone"] => module.security-vpc.subnets[k] if startswith(k, "fgt_login_") }
      enable_public_ip  = true
      source_dest_check = true
      security_groups   = [module.security-vpc.security_group[var.intf_security_group["login_port"]]]
    },
    internal_traffic = {
      device_index    = 1
      to_gwlb         = true
      subnet_id_map   = { for k, v in local.subnets : v["availability_zone"] => module.security-vpc.subnets[k] if startswith(k, "fgt_internal_") }
      security_groups = [module.security-vpc.security_group[var.intf_security_group["internal_port"]]]
    },
    sync = {
      device_index    = 2
      subnet_id_map   = { for k, v in local.subnets : v["availability_zone"] => module.security-vpc.subnets[k] if startswith(k, "fgt_sync_") }
      security_groups = [module.security-vpc.security_group[coalesce(var.intf_security_group["sync_port"], var.intf_security_group["internal_port"])]]
    }
  }
}

# Create FortiGate Auto Scaling group - BYOL baseline (fixed size, VM04)
module "fgt_asg_byol" {
  source = "../../modules/fortigate/fgt_asg"

  template_name              = var.template_name_byol
  keypire_name               = var.keypair
  availability_zones         = var.availability_zones
  license_type               = "byol"
  fgt_version                = var.fgt_version
  instance_type              = var.instance_type_byol
  fgt_password               = var.fgt_password
  fgt_multi_vdom             = var.fgt_multi_vdom
  lic_s3_name                = var.lic_s3_name
  lic_folder_path            = var.lic_folder_path
  asg_desired_capacity       = var.byol_asg_size
  asg_max_size               = var.byol_asg_size
  asg_min_size               = var.byol_asg_size
  enable_fgt_fgsp            = var.enable_fgt_fgsp
  fgt_fgsp_password          = var.fgt_fgsp_password
  fgt_fgsp_group_name        = var.fgt_fgsp_group_name
  fgt_fgsp_group_id          = var.fgt_fgsp_group_id
  fgt_fgsp_sync_device_index = var.fgt_fgsp_sync_device_index
  network_interfaces         = local.fgt_network_interfaces
  create_geneve_for_all_az   = var.enable_cross_zone_load_balancing
  gwlb_ips                   = module.security-vpc-gwlb.gwlb_ips
  asg_name                   = var.asg_name_byol
  fixed_eip_count            = var.byol_fixed_eip ? var.byol_asg_size : 0
  # GWLB target group is target_type "ip": the Lambda registers port2's IP, so the ASG does not attach it.
  asg_health_check_type = "EC2"
  asg_gwlb_tgp          = []
  gwlb_tgp_arn          = module.security-vpc-gwlb.gwlb_tgp.arn
  lambda_timeout        = 900
  user_conf             = var.user_conf
  fgt_login_port_number = var.fgt_login_port_number
  tags = {
    general = merge(
      var.general_tags,
      {
        created_from = "Terraform"
      }
    ),
    instance = {
      role = "byol-baseline"
    }
  }
  depends_on = [
    module.security-vpc,
    module.security-vpc-gwlb
  ]
}

# Create FortiGate Auto Scaling group - on-demand burst (16-core, PAYG, scales 0->3)
module "fgt_asg_ondemand" {
  source = "../../modules/fortigate/fgt_asg"

  template_name              = var.template_name_ondemand
  keypire_name               = var.keypair
  availability_zones         = var.availability_zones
  license_type               = "on_demand"
  fgt_version                = var.fgt_version
  instance_type              = var.instance_type_ondemand
  fgt_password               = var.fgt_password
  fgt_multi_vdom             = false
  asg_desired_capacity       = var.ondemand_asg_desired_capacity
  asg_max_size               = var.ondemand_asg_max_size
  asg_min_size               = var.ondemand_asg_min_size
  enable_fgt_fgsp            = var.enable_fgt_fgsp
  fgt_fgsp_password          = var.fgt_fgsp_password
  fgt_fgsp_group_name        = var.fgt_fgsp_group_name
  fgt_fgsp_group_id          = var.fgt_fgsp_group_id
  fgt_fgsp_sync_device_index = var.fgt_fgsp_sync_device_index
  network_interfaces         = local.fgt_network_interfaces
  create_geneve_for_all_az   = var.enable_cross_zone_load_balancing
  gwlb_ips                   = module.security-vpc-gwlb.gwlb_ips
  asg_name                   = var.asg_name_ondemand
  # GWLB target group is target_type "ip": the Lambda registers port2's IP, so the ASG does not attach it.
  asg_health_check_type = "EC2"
  asg_gwlb_tgp          = []
  gwlb_tgp_arn          = module.security-vpc-gwlb.gwlb_tgp.arn
  scale_policies        = var.scale_policies
  scheduled_actions     = var.scheduled_actions
  dynamodb_table_name   = module.fgt_asg_byol.dynamodb_table_name
  lambda_timeout        = 900
  user_conf             = var.user_conf
  fgt_login_port_number = var.fgt_login_port_number
  tags = {
    general = merge(
      var.general_tags,
      {
        created_from = "Terraform"
      }
    ),
    instance = {
      role = "ondemand-burst"
    }
  }
  depends_on = [
    module.security-vpc,
    module.security-vpc-gwlb
  ]
}

# Create Cloudwatch Alarm 
resource "aws_cloudwatch_metric_alarm" "hybrid_asg" {
  for_each = var.cloudwatch_alarms

  alarm_name          = each.key
  comparison_operator = lookup(each.value, "comparison_operator", null)
  evaluation_periods  = lookup(each.value, "evaluation_periods", null)
  metric_name         = lookup(each.value, "metric_name", null)
  namespace           = lookup(each.value, "namespace", null)
  period              = lookup(each.value, "period", null)
  statistic           = lookup(each.value, "statistic", null)
  threshold           = lookup(each.value, "threshold", null)
  dimensions          = lookup(each.value, "dimensions", null)
  alarm_description   = lookup(each.value, "alarm_description", null)
  datapoints_to_alarm = lookup(each.value, "datapoints_to_alarm", null)
  alarm_actions       = lookup(each.value, "alarm_asg_policies", null) == null ? null : [for k in each.value["alarm_asg_policies"] : module.fgt_asg_ondemand.asg_policy_list[k].arn if lookup(module.fgt_asg_ondemand.asg_policy_list, k, null) != null]
}

# Create Gateway Load Balancer including GWLB Endpoints
module "security-vpc-gwlb" {
  source = "../../modules/aws/gwlb"

  gwlb_name                        = var.gwlb_name
  subnets                          = [for k, v in module.security-vpc.subnets : v if startswith(k, "fgt_internal_")]
  tgp_name                         = var.tgp_name
  target_type                      = "ip"
  deregistration_delay             = 30
  enable_cross_zone_load_balancing = var.enable_cross_zone_load_balancing
  health_check = {
    port     = 80
    protocol = "TCP"
  }
  vpc_id       = module.security-vpc.vpc_id
  gwlb_ln_name = "gwlb-ln"
  gwlb_endps   = local.gwlb_endps
  depends_on = [
    module.security-vpc
  ]
}

# Create VPC route table of traffic to Internet Gateway in subnets of Gateway Loadbalancer Endpoint under Spoke VPC
locals {
  spkvpc_rt = merge([
    for vpc_name, vpc_content in local.spk_vpc_existing : merge([
      for rt_name, rt_content in vpc_content.route_tables : {
        "${rt_name}" = merge(
          rt_content,
          {
            vpc_id = vpc_content.vpc_id
          }
        )
      }
    ]...) if lookup(vpc_content, "route_tables", false) != false
  ]...)
}

module "spkvpc-rt" {
  source = "../../modules/aws/vpc_route_table"

  for_each    = local.spkvpc_rt
  vpc_id      = each.value["vpc_id"]
  rt_name     = each.key
  existing_rt = lookup(each.value, "existing_rt", null)
  routes = lookup(each.value, "routes", false) == false ? null : {
    for r_name, r_content in each.value.routes : r_name => merge(
      { for k, v in r_content : k => v if k != "gwlbe_subnet_id" },
      lookup(r_content, "gwlbe_subnet_id", null) == null ? {} : {
        vpc_endpoint_id = [for ep_name, ep_id in module.security-vpc-gwlb.gwlb_endps : ep_id if endswith(ep_name, r_content.gwlbe_subnet_id)][0]
      }
    )
  }
  rt_association_subnets  = lookup(each.value, "rt_association_subnets", [])
  rt_association_gateways = lookup(each.value, "rt_association_gateways", [])
}

# Route tables of the spoke VPCs created by the template (create_spk_vpc = true)
#   <vpc>-igw-inbound       : edge association on the IGW, return traffic to each pc subnet goes to the GWLBE of the same AZ
#   <vpc>-gwlbe-outbound    : GWLBE subnets, 0.0.0.0/0 to the IGW
#   <vpc>-pc-outbound-<az>  : pc subnet of the AZ, 0.0.0.0/0 to the GWLBE of the same AZ (north-south)
#                             enable_tgw = true: other spoke CIDRs -> TGW (east-west, inspected in the security VPC)
locals {
  spkvpc_rt_new = merge([
    for vpc_name, v in local.spk_vpc_new : merge(
      {
        "${vpc_name}-igw-inbound" = {
          vpc_id = module.spk-vpc[vpc_name].vpc_id
          routes = {
            for az in v.azs : az => {
              destination_cidr_block = local.spk_vpc_new_subnets[vpc_name]["${vpc_name}-pc-${az}"].cidr_block
              vpc_endpoint_id        = module.security-vpc-gwlb.gwlb_endps["gwlbe-${vpc_name}-${az}"]
            }
          }
          rt_association_subnets  = []
          rt_association_gateways = [module.spk-vpc[vpc_name].igw]
        }
        "${vpc_name}-gwlbe-outbound" = {
          vpc_id = module.spk-vpc[vpc_name].vpc_id
          routes = {
            default = {
              destination_cidr_block = "0.0.0.0/0"
              gateway_id             = module.spk-vpc[vpc_name].igw
            }
          }
          rt_association_subnets  = [for az in v.azs : module.spk-vpc[vpc_name].subnets["${vpc_name}-gwlbe-${az}"]]
          rt_association_gateways = []
        }
      },
      {
        for az in v.azs : "${vpc_name}-pc-outbound-${az}" => {
          vpc_id = module.spk-vpc[vpc_name].vpc_id
          routes = merge(
            {
              default = {
                destination_cidr_block = "0.0.0.0/0"
                vpc_endpoint_id        = module.security-vpc-gwlb.gwlb_endps["gwlbe-${vpc_name}-${az}"]
              }
            },
            {
              for cidr in(var.enable_tgw ? local.all_spoke_cidrs : []) : "to_${replace(cidr, "/", "_")}" => {
                destination_cidr_block = cidr
                transit_gateway_id     = local.tgw_id
              } if cidr != v.cidr
            }
          )
          rt_association_subnets  = [module.spk-vpc[vpc_name].subnets["${vpc_name}-pc-${az}"]]
          rt_association_gateways = []
        }
      }
    )
  ]...)
}

module "spkvpc-rt-new" {
  source = "../../modules/aws/vpc_route_table"

  for_each                = local.spkvpc_rt_new
  vpc_id                  = each.value.vpc_id
  rt_name                 = each.key
  routes                  = each.value.routes
  rt_association_subnets  = each.value.rt_association_subnets
  rt_association_gateways = each.value.rt_association_gateways
  # TGW routes need the spoke VPC attachment to exist first
  depends_on = [
    module.spk_vpc_new_tgw_attachment
  ]
}

# ---------------------------------------------------------------------------
# Test servers (create_test_servers = true, needs create_spk_vpc = true)
# One Ubuntu 24.04 server per new spoke VPC, in the pc subnet. Spoke VPC n (sorted by name) uses AZ n mod <AZ count>,
# so 2 spoke VPCs land in 2 different AZs. Each server gets an EIP.
#   North-south: Internet -> IGW -> igw-inbound RT -> GWLBE -> FortiGate -> GWLBE -> server (and back the same way)
#   East-west  : server -> pc RT (spoke CIDR -> TGW) -> security VPC -> FortiGate -> TGW -> other spoke
# Each server runs a small web page on port 80 showing its name and IP.
# ---------------------------------------------------------------------------
locals {
  test_servers = var.create_test_servers ? {
    for i, vpc_name in sort(keys(local.spk_vpc_new)) : "${vpc_name}-server" => {
      vpc_name = vpc_name
      az       = local.spk_vpc_new[vpc_name].azs[i % length(local.spk_vpc_new[vpc_name].azs)]
    }
  } : {}
}

data "aws_ami" "ubuntu" {
  count       = var.create_test_servers ? 1 : 0
  most_recent = true
  owners      = ["099720109477"] # Canonical

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }
  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

resource "aws_security_group" "test_server" {
  for_each = var.create_test_servers ? local.spk_vpc_new : {}

  name        = "${each.key}-test-server"
  description = "Test server in spoke VPC ${each.key}"
  vpc_id      = module.spk-vpc[each.key].vpc_id

  ingress {
    description = "SSH"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = var.test_server_ingress_cidrs
  }
  ingress {
    description = "HTTP"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = var.test_server_ingress_cidrs
  }
  ingress {
    description = "ICMP"
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
    cidr_blocks = var.test_server_ingress_cidrs
  }
  ingress {
    description = "All traffic from spoke VPCs (east-west tests)"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = local.all_spoke_cidrs
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
  tags = merge(var.general_tags, { Name = "${each.key}-test-server" })
}

resource "aws_instance" "test_server" {
  for_each = local.test_servers

  ami                    = data.aws_ami.ubuntu[0].id
  instance_type          = var.test_server_instance_type
  key_name               = var.keypair
  subnet_id              = module.spk-vpc[each.value.vpc_name].subnets["${each.value.vpc_name}-pc-${each.value.az}"]
  vpc_security_group_ids = [aws_security_group.test_server[each.value.vpc_name].id]

  user_data = <<-EOT
    #!/bin/bash
    hostnamectl set-hostname ${each.key}
    mkdir -p /var/www
    echo "<h1>${each.key} $(hostname -I)</h1>" > /var/www/index.html
    cat > /etc/systemd/system/testweb.service <<EOF
    [Unit]
    Description=Test web page
    After=network-online.target
    [Service]
    ExecStart=/usr/bin/python3 -m http.server 80 --directory /var/www
    Restart=always
    [Install]
    WantedBy=multi-user.target
    EOF
    systemctl daemon-reload
    systemctl enable --now testweb
  EOT

  tags = merge(var.general_tags, { Name = each.key })

  # Routes must be in place before boot so the first traffic already goes through the FortiGate
  depends_on = [
    module.spkvpc-rt-new
  ]
}

resource "aws_eip" "test_server" {
  for_each = local.test_servers

  domain   = "vpc"
  instance = aws_instance.test_server[each.key].id
  tags     = merge(var.general_tags, { Name = "${each.key}-eip" })
}

# ---------------------------------------------------------------------------
# Time-based scaling of the on-demand ASG (variable schedule_windows)
# The window start runs the SAME scale-out policy as the CPU alarm (e.g. +3), so time and CPU scale by the same step.
#   start : ExecutePolicy(scale_out_policy) + DisableAlarmActions(hold_alarms)
#           -> +N instances; the CPU scale-in alarm is paused, so the added instances stay for the whole window.
#   end   : EnableAlarmActions(hold_alarms)
#           -> the CPU alarms decide again (low CPU scales in step by step, high CPU keeps the instances).
# max_size of the ASG caps the total (e.g. 3 -> 6 -> 9 -> 10).
# ---------------------------------------------------------------------------
locals {
  # ASG style "m h dom mon dow" -> EventBridge Scheduler "cron(m h dom mon dow year)"; one of dom/dow must be "?"
  schedule_crons = {
    for name, w in var.schedule_windows : name => {
      for edge in ["start", "end"] : edge => (
        split(" ", w[edge])[4] == "*" ?
        "cron(${join(" ", slice(split(" ", w[edge]), 0, 4))} ? *)" :
        "cron(${join(" ", slice(split(" ", w[edge]), 0, 2))} ? ${join(" ", slice(split(" ", w[edge]), 3, 5))} *)"
      )
    }
  }
}

data "aws_iam_policy_document" "scheduler_assume" {
  count = length(var.schedule_windows) > 0 ? 1 : 0
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["scheduler.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "scheduler" {
  count              = length(var.schedule_windows) > 0 ? 1 : 0
  name_prefix        = "fgt-asg-scheduler-"
  assume_role_policy = data.aws_iam_policy_document.scheduler_assume[0].json
  tags               = var.general_tags
}

resource "aws_iam_role_policy" "scheduler" {
  count = length(var.schedule_windows) > 0 ? 1 : 0
  name  = "fgt-asg-scheduler"
  role  = aws_iam_role.scheduler[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["autoscaling:ExecutePolicy"]
        Resource = [module.fgt_asg_ondemand.asg_group.arn]
      },
      {
        Effect   = "Allow"
        Action   = ["cloudwatch:DisableAlarmActions", "cloudwatch:EnableAlarmActions"]
        Resource = [for k, a in aws_cloudwatch_metric_alarm.hybrid_asg : a.arn]
      }
    ]
  })
}

resource "aws_scheduler_schedule" "window_scale_out" {
  for_each = var.schedule_windows

  name                         = "${each.key}-scale-out"
  schedule_expression          = local.schedule_crons[each.key].start
  schedule_expression_timezone = lookup(each.value, "time_zone", "Asia/Shanghai")
  flexible_time_window {
    mode = "OFF"
  }
  target {
    arn      = "arn:aws:scheduler:::aws-sdk:autoscaling:executePolicy"
    role_arn = aws_iam_role.scheduler[0].arn
    input = jsonencode({
      AutoScalingGroupName = module.fgt_asg_ondemand.asg_group.name
      PolicyName           = module.fgt_asg_ondemand.asg_policy_list[each.value.scale_out_policy].name
      HonorCooldown        = false
    })
  }
}

resource "aws_scheduler_schedule" "window_hold" {
  for_each = { for k, w in var.schedule_windows : k => w if length(lookup(w, "hold_alarms", [])) > 0 }

  name                         = "${each.key}-hold-scale-in"
  schedule_expression          = local.schedule_crons[each.key].start
  schedule_expression_timezone = lookup(each.value, "time_zone", "Asia/Shanghai")
  flexible_time_window {
    mode = "OFF"
  }
  target {
    arn      = "arn:aws:scheduler:::aws-sdk:cloudwatch:disableAlarmActions"
    role_arn = aws_iam_role.scheduler[0].arn
    input    = jsonencode({ AlarmNames = [for a in each.value.hold_alarms : aws_cloudwatch_metric_alarm.hybrid_asg[a].alarm_name] })
  }
}

resource "aws_scheduler_schedule" "window_release" {
  for_each = { for k, w in var.schedule_windows : k => w if length(lookup(w, "hold_alarms", [])) > 0 }

  name                         = "${each.key}-release-scale-in"
  schedule_expression          = local.schedule_crons[each.key].end
  schedule_expression_timezone = lookup(each.value, "time_zone", "Asia/Shanghai")
  flexible_time_window {
    mode = "OFF"
  }
  target {
    arn      = "arn:aws:scheduler:::aws-sdk:cloudwatch:enableAlarmActions"
    role_arn = aws_iam_role.scheduler[0].arn
    input    = jsonencode({ AlarmNames = [for a in each.value.hold_alarms : aws_cloudwatch_metric_alarm.hybrid_asg[a].alarm_name] })
  }
}
