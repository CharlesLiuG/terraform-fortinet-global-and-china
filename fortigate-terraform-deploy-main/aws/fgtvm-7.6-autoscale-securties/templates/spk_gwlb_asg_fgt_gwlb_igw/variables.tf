## Root config
variable "region" {
  description = "The region to deploy the VPC."
  type        = string
}

variable "keypair" {
  description = "The keypair for accessing the FortiGate instances."
  type        = string
}

## Tag
variable "general_tags" {
  description = "The tags that will apply to all resouces."
  type        = map(string)
}

## VPC
variable "vpc_name" {
  description = "VPC name for the security VPC."
  type        = string
  default     = "security-vpc"
}

variable "igw_name" {
  description = "Internet Gateway name for the security VPC."
  type        = string
  default     = "security-vpc-igw"
}

variable "existing_security_vpc" {
  description = <<-EOF
    Using existing VPC. 
    If the id is specified, will use this VPC ID. Otherwise, will search the VPC based on the given infomation.
    Options:
        - cidr_block :  Cidr block of the desired VPC.
        - id         :  ID of the specific VPC.
        - name       :  Name of the specific VPC to retrieve.
        - tags       :  Map of tags, each pair of which must exactly match a pair on the desired VPC.
        
    Example:
    ```
    existing_security_vpc = {
        name = "Security_VPC"
        tags = {
            \<Option\> = \<Option value\>
        }
    }
    ```
    EOF
  type        = any
  default     = null
  validation {
    condition = var.existing_security_vpc == null ? true : alltrue([
      for k, v in var.existing_security_vpc : contains([
        "cidr_block",
        "id",
        "name",
        "tags"
      ], k)
    ])
    error_message = "One or more argument(s) can not be identified, available options: cidr_block, id, name, tags."
  }
}

variable "security_groups" {
  description = <<-EOF
    Security groups configuration for the target VPC.
    Format:
    ```
        security_groups = {
            \<Security group name\> = {
                description = "\<Description\>"
                ingress     = {
                    \<Rule name1\> = {
                        \<Option\> = \<Option value\>
                    }
                }
                egress     = {
                    \<Rule name1\> = {
                        \<Option\> = \<Option value\>
                    }
                }
            }
        }
    ```
    Security groups options:
        - description  : (Optional|string) Security group description. Cannot be empty string(""), and also can not be updated after created. This field maps to the AWS `GroupDescription` attribute, for which there is no Update API. If you'd like to classify your security groups in a way that can be updated, use `tags`.
        - ingress      : (Optional|map) Configuration block for ingress rules.
        - egress       : (Optional|map) Configuration block for egress rules.

    Ingress options:
        - from_port         : (Required|string) Start port (or ICMP type number if protocol is icmp or icmpv6).
        - to_port           : (Required|string) End range port (or ICMP code if protocol is icmp).
        - protocol          : (Required|string) Protocol.
        - cidr_blocks       : (Optional|list)  List of CIDR blocks.
        - description       : (Optional|string) Description of this ingress rule.
        - ipv6_cidr_blocks  : (Optional|list) List of IPv6 CIDR blocks.
        - prefix_list_ids   : (Optional|list) List of Prefix List IDs.
        - security_groups   : (Optional|list) List of security groups. A group name can be used relative to the default VPC. Otherwise, group ID.
    
    Egress options:
        - from_port         : (Required|string) Start port (or ICMP type number if protocol is icmp).
        - to_port           : (Required|string) End range port (or ICMP code if protocol is icmp).
        - protocol          : (Required|string) Protocol.
        - cidr_blocks       : (Optional|list)  List of CIDR blocks.
        - description       : (Optional|string) Description of this egress rule.
        - ipv6_cidr_blocks  : (Optional|list) List of IPv6 CIDR blocks.
        - prefix_list_ids   : (Optional|list) List of Prefix List IDs.
        - security_groups   : (Optional|list) List of security groups. A group name can be used relative to the default VPC. Otherwise, group ID.
    
    Example:
    ```
    security_groups = {
        secgrp1 = {
            description = "Security group by Terraform"
            ingress     = {
                https = {
                    from_port         = "443"
                    to_port           = "443"
                    protocol          = "tcp"
                    cidr_blocks       = [ "0.0.0.0/0" ]
                }
            }
            egress     = {
                all_traffic = {
                    from_port         = "0"
                    to_port           = "0"
                    protocol          = "tcp"
                    cidr_blocks       = [ "0.0.0.0/0" ]
                }
            }
        }
    }
    ```
  EOF
  type        = any
  default     = {}
  validation {
    condition = var.security_groups == null ? true : alltrue([
      for k, v in var.security_groups : alltrue([
        for sk, sv in v : contains([
          "description",
          "ingress",
        "egress"], sk)
      ])
    ])
    error_message = "One or more argument(s) can not be identified, available options: description, ingress, egress."
  }
  validation {
    condition = var.security_groups == null ? true : alltrue([
      for k, v in var.security_groups :
      alltrue([
        for sk, sv in v : contains(["ingress", "egress"], sk) ? alltrue([
          for rk, rv in sv : alltrue([
            for srk, srv in rv : contains([
              "from_port",
              "to_port",
              "protocol",
              "cidr_blocks",
              "description",
              "ipv6_cidr_blocks",
              "prefix_list_ids",
              "security_groups"
            ], srk)
          ])
        ]) : true
      ])
    ])
    error_message = "One or more argument(s) on ingress or egress can not be identified, available options: from_port, to_port, protocol, cidr_blocks, description, ipv6_cidr_blocks, prefix_list_ids, security_groups."
  }
}

variable "availability_zones" {
  description = "Availability Zones"
  type        = list(string)
}

variable "spoke_cidr_list" {
  description = "The IPv4 CIDR block list for the spoke VPCs."
  type        = list(string)
}

variable "vpc_cidr_block" {
  description = "The IPv4 CIDR block for the VPC."
  type        = string
  validation {
    condition     = tonumber(element(split("/", var.vpc_cidr_block), 1)) <= 24
    error_message = <<-EOF
    Auto set subnet do not support netmask larger then 24. Current netmask is "${tonumber(element(split("/", var.vpc_cidr_block), 1))}". Please provide a CIDR block with netmask smaler or equal to 24. Otherwise, please delete this validation and provide the variable \"subnets\" manually.
    The format should be 4 subnets for each AZ, and the name prefix should be \"fgt_login_\", \"fgt_internal_\", \"tgw_attachment_\", \"gwlbe_\".
    Here is an example:
    ```
      subnets = {
        fgt_login_2a = {
          cidr_block        = "10.0.0.0/24"
          availability_zone = "us-east-2a"
        },
        fgt_internal_2a = {
          cidr_block        = "10.0.1.0/24"
          availability_zone = "us-east-2a"
        },
        tgw_attachment_2a = {
          cidr_block        = "10.0.2.0/24"
          availability_zone = "us-east-2a"
        },
        gwlbe_2a = {
          cidr_block        = "10.0.3.0/24"
          availability_zone = "us-east-2a"
        },
        fgt_login_2b = {
          cidr_block        = "10.0.10.0/24"
          availability_zone = "us-east-2b"
        },
        fgt_internal_2b = {
          cidr_block        = "10.0.11.0/24"
          availability_zone = "us-east-2b"
        },
        tgw_attachment_2b = {
          cidr_block        = "10.0.12.0/24"
          availability_zone = "us-east-2b"
        },
        gwlbe_2b = {
          cidr_block        = "10.0.13.0/24"
          availability_zone = "us-east-2b"
        }
      }
    ```
    EOF
  }
}

variable "subnets" {
  description = <<-EOF
        Subnets configuration for the target VPC.
        Format:
        ```
            subnets = {
                \<Subnet name\> = {
                    \<Option\> = \<Option value\>
                }
            }
        ```
        Subnet options:
            - cidr_block  : (Optional|string) The IPv4 CIDR block for the subnet.
            - availability_zone  : (Optional|string) AZ for the subnet.
            - map_public_ip_on_launch  : (Optional|string) Specify true to indicate that instances launched into the subnet should be assigned a public IP address. Default is false.
        Example:
        ```
        subnets = {
            fgt_asg = {
                cidr_block = "10.0.1.0/24"
                availability_zone = "us-west-2a"
            }
        }
        ```    
    EOF
  type        = any
  default     = {}
  validation {
    condition = var.subnets == null ? true : alltrue([
      for k, v in var.subnets : alltrue([
        for sk, sv in v : contains([
          "cidr_block",
          "availability_zone",
          "map_public_ip_on_launch"
        ], sk)
      ])
    ])
    error_message = "One or more argument(s) can not be identified, available options: cidr_block, availability_zone, map_public_ip_on_launch."
  }
}

## Auto scale groups (hybrid: BYOL baseline + on-demand burst)
variable "template_name_byol" {
  description = "Instance template name for the BYOL baseline ASG."
  type        = string
  default     = "fgt-asg-template-byol"
}

variable "template_name_ondemand" {
  description = "Instance template name for the on-demand burst ASG."
  type        = string
  default     = "fgt-asg-template-ondemand"
}

variable "asg_name_byol" {
  description = "Auto scale group name for the BYOL baseline FortiGate instances."
  type        = string
  default     = "fgt-asg-byol"
}

variable "asg_name_ondemand" {
  description = "Auto scale group name for the on-demand burst FortiGate instances."
  type        = string
  default     = "fgt-asg-ondemand"
}

variable "byol_fixed_eip" {
  description = "If true, create byol_asg_size fixed EIPs for the BYOL management port (port1). A replaced BYOL instance gets one of the same addresses."
  type        = bool
  default     = true
}

variable "byol_asg_size" {
  description = "Number of BYOL baseline instances. This is fixed: min = max = desired."
  type        = number
  default     = 2
}

variable "ondemand_asg_desired_capacity" {
  description = "Baseline desired capacity of the on-demand burst ASG. Normally 0."
  type        = number
  default     = 0
}

variable "ondemand_asg_max_size" {
  description = "Maximum size of the on-demand burst ASG."
  type        = number
}

variable "ondemand_asg_min_size" {
  description = "Minimum size of the on-demand burst ASG."
  type        = number
  default     = 0
}

variable "lic_s3_name" {
  description = "AWS S3 bucket name that contains FortiGate license files or token json file (BYOL baseline)."
  type        = string
  default     = null
}

variable "scale_policies" {
  description = <<-EOF
  Auto Scaling group scale policies for the on-demand burst ASG. See modules/fortigate/fgt_asg for full format.
  Example: SimpleScaling with ExactCapacity 3 (scale out) / 0 (scale in).
  EOF

  type    = any
  default = {}
}

variable "scheduled_actions" {
  description = <<-EOF
  Scheduled scaling actions for the on-demand burst ASG. See modules/fortigate/fgt_asg for full format.
  Default example in terraform.tfvars.txt: weekday 09:00 scale out to 3, weekday 15:00 scale in to 0, Asia/Shanghai.
  EOF

  type    = any
  default = {}
}

## FGT instance
variable "fgt_version" {
  description = "Provide the FortiGate version for the FortiGate instances. If the whole version been provided, please make sure the version is exist. If part of version been provided, such as 7.2, will using the latest release of this version. Default is 7.2."
  default     = "7.2"
  type        = string
}

variable "instance_type_byol" {
  description = "EC2 instance type for the BYOL baseline FortiGate instances. FortiGate-VM04 = 4 vCPU, e.g. c5.xlarge."
  default     = "c5.xlarge"
  type        = string
}

variable "instance_type_ondemand" {
  description = "EC2 instance type for the on-demand burst FortiGate instances. 16 vCPU, e.g. c5.4xlarge."
  default     = "c5.4xlarge"
  type        = string
}

variable "fgt_password" {
  description = "FortiGate instance login password. This is required for BYOL type of FortiGate instance since we need to upload the license to the instance by lambda function."
  type        = string
}

variable "fgt_multi_vdom" {
  description = "Flag of FortiGate instance vdom type. `true` will be multi-vdom mode. `false` will be single-vdom mode. Default is `false`."
  type        = string
  default     = false
}

variable "lic_folder_path" {
  description = "Folder path of FortiGate license files or token json file."
  type        = string
  default     = ""
}

variable "user_conf" {
  description = <<EOF
  User configuration in CLI format that will applied to the FortiGate instance.
  The module do not cover the firewall policy generation. So, user should configure the firewall policy by this argumet.
  FortiGate instance port name format:
    1. For FortiGate port, the name should be 'port'+(device_index + 1). For example, if the device_index is 0, the the port name will be 'port1'.
    2. For interface tunnel with GEVEN protocol (used for connecting with GWLB target group), the name will be 'aws-'+portname. For example, if the tunnel is under port1, then the port name of this interface tunnel will be 'aws-port1'.
  EOF
  default     = ""
}

variable "intf_security_group" {
  description = "Security group map for FortiGate instance instances."
  type = object({
    login_port    = string
    internal_port = string
    # FGSP sync port (port3). Defaults to internal_port. Must allow UDP 703, TCP 702 and HA heartbeat between FortiGates.
    sync_port = optional(string)
  })
}

variable "enable_fgt_fgsp" {
  description = <<-EOF
  If true, the Lambda function configures FGSP on every FortiGate instance:
  session synchronization (config system standalone-cluster) and primary -> secondary
  configuration synchronization (system ha standalone-config-sync) over unicast, layer 3.
  The peer list follows the instances that exist: it is rebuilt when an instance is launched or terminated.
  EOF
  type        = bool
  default     = false
}

variable "fgt_fgsp_password" {
  description = "Password of the FGSP / standalone-config-sync group (system ha password)."
  type        = string
  default     = ""
  sensitive   = true
}

variable "fgt_fgsp_group_name" {
  description = "Name of the standalone-config-sync group (system ha group-name)."
  type        = string
  default     = "fgt-asg-fgsp"
}

variable "fgt_fgsp_group_id" {
  description = "standalone-group-id of FGSP (0-255). Must be the same on all members."
  type        = number
  default     = 1
}

variable "fgt_fgsp_sync_device_index" {
  description = "device_index of the FortiGate network interface used for FGSP heartbeat and session sync. Default 2 = port3 (dedicated sync port). Do not use the management or GENEVE port: the HA heartbeat device is taken out of normal routing."
  type        = number
  default     = 2
}

variable "fgt_login_port_number" {
  description = "The port number for the FortiGate instance. Should set this parameter if the port number for FortiGate instance login is not 443."
  type        = string
  default     = ""
}

## Cloudwatch Alarm 
variable "cloudwatch_alarms" {
  description = <<-EOF
    Cloudwatch Alarm configuration.
    Format:
    ```
      cloudwatch_alarms = {
        \<Cloudwatch Alarm name\> = {
            \<Option name\> = \<Option value\>
        }
      }
    ```
    Cloudwatch Alarm options:
        - comparison_operator     : (Optional|string) The arithmetic operation to use when comparing the specified Statistic and Threshold. The specified Statistic value is used as the first operand. Either of the following is supported: GreaterThanOrEqualToThreshold, GreaterThanThreshold, LessThanThreshold, LessThanOrEqualToThreshold. Additionally, the values LessThanLowerOrGreaterThanUpperThreshold, LessThanLowerThreshold, and GreaterThanUpperThreshold are used only for alarms based on anomaly detection models.
        - evaluation_periods      : (Optional|number) The number of periods over which data is compared to the specified threshold.
        - metric_name             : (Optional|string) The name for the alarm's associated metric.
        - namespace               : (Optional|string) The namespace for the alarm's associated metric.
        - period                  : (Optional|number) The period in seconds over which the specified statistic is applied. Valid values are 10, 30, or any multiple of 60.
        - statistic               : (Optional|string) The statistic to apply to the alarm's associated metric. Either of the following is supported: SampleCount, Average, Sum, Minimum, Maximum.
        - threshold               : (Optional|list) The value against which the specified statistic is compared. This parameter is required for alarms based on static thresholds, but should not be used for alarms based on anomaly detection models.
        - dimensions              : (Optional|map) The dimensions for the alarm's associated metric.
        - alarm_description       : (Optional|string) The description for the alarm.
        - datapoints_to_alarm     : (Optional|number) The number of datapoints that must be breaching to trigger the alarm.
        - alarm_asg_policies      : (Optional|list) The list of auto-scale policy names to execute when this alarm transitions into an ALARM state from any other state.
    Example:
    ```
    cloudwatch_alarms = {
      cpu_above_80 = {
        comparison_operator = "GreaterThanOrEqualToThreshold"
        evaluation_periods  = 2
        metric_name         = "CPUUtilization"
        namespace           = "AWS/EC2"
        period              = 120
        statistic           = "Average"
        threshold           = 80
        dimensions = {
          AutoScalingGroupName = "fgt_asg_byol"
        }
        alarm_description = "This metric monitors average ec2 cpu utilization of Auto Scale group fgt_asg_byol."
        datapoints_to_alarm = 1
        alarm_asg_policies     = ["cpu_above_80"]
      }
    }
    ```
  EOF
  type        = any
  default     = {}
  validation {
    condition = var.cloudwatch_alarms == null ? true : alltrue([
      for k, v in var.cloudwatch_alarms : alltrue([
        for sk, sv in v : contains([
          "comparison_operator",
          "evaluation_periods",
          "metric_name",
          "namespace",
          "period",
          "statistic",
          "threshold",
          "dimensions",
          "alarm_description",
          "datapoints_to_alarm",
          "alarm_asg_policies"
        ], sk)
      ])
    ])
    error_message = "One or more argument(s) can not be identified, available options: comparison_operator, evaluation_periods, metric_name, namespace, period, statistic, threshold, dimensions, alarm_description, datapoints_to_alarm, alarm_asg_policies."
  }
}

## Gateway Load Balancer
variable "gwlb_name" {
  description = "Gateway Load Balancer name."
  type        = string
  default     = "gwlb-fgt"
}

variable "tgp_name" {
  description = "Target Group name. The target group is type ip; the name differs from the old instance-type group so it can be replaced with create_before_destroy."
  type        = string
  default     = "gwlb-tgp-fgt-ip"
}

variable "enable_cross_zone_load_balancing" {
  description = "If true, cross-zone load balancing of the load balancer will be enabled."
  type        = bool
  default     = null
}

## Spoke VPC
variable "create_spk_vpc" {
  description = <<-EOF
    Spoke VPC mode switch. Default is false.
    - false : use existing spoke VPCs. Each entry of spk_vpc uses vpc_id, gwlbe_subnet_ids and route_tables.
    - true  : create the spoke VPCs. Each entry of spk_vpc uses vpc_cidr_block and availability_zones (optional, default var.availability_zones).
              Per AZ the template creates subnet <vpc>-gwlbe-<az> and <vpc>-pc-<az>, plus an IGW and the route tables
              <vpc>-igw-inbound, <vpc>-gwlbe-outbound and <vpc>-pc-outbound-<az>.
              Subnets are /24 when the VPC prefix is /20 or shorter (otherwise prefix + 4). gwlbe subnets take the first
              indexes, pc subnets follow. Example 10.1.0.0/16 with 2 AZs: gwlbe 10.1.0.0/24, 10.1.1.0/24; pc 10.1.2.0/24, 10.1.3.0/24.
    Fields of the other mode are ignored, so both sets can stay in spk_vpc and only this switch changes.
    EOF
  type        = bool
  default     = false
}

variable "spk_vpc" {
  description = <<-EOF
    Spoke VPC configuration. VPC ID and Subnet IDs shold be provided. This module will create Gateway Load Balancer Endpoint under each subnet, and create VPC route tables to IGW with the subnet associated if argument `.
    Format:
    ```
        spk_vpc = {
            \<Spoke VPC name\> = {
                vpc_id = "\<VPC_ID\>"
                gwlbe_subnet_ids     = [
                  "SUBNET_ID"
                ]
                route_tables = {
                  \<Spoke VPC name\> = {
                    \<Option\> = \<Option value\>
                  }
                }
            }
        }
    ```
    Spoke VPC options (create_spk_vpc = true):
        - vpc_cidr_block     : (Required|string) CIDR block of the new spoke VPC.
        - availability_zones : (Optional|list) AZs of the new spoke VPC. Default var.availability_zones.
    Spoke VPC options (create_spk_vpc = false):
        - vpc_id     : (Optional|string) Spoke VPC ID.
        - gwlbe_subnet_ids : (Optional|list) Subnet ID list.
        - route_tables     : (Optional|map) Route table configurations. Please check the detailed configuration requirement on module vpc_route_table. Note: if the target argument is the Gateway Load Balancer Endpoint created by the template, use `gwlbe_subnet_id` to specify the subnet ID of the target GWLBE.
    Example:
    ```
    spk_vpc = {
      "spk_vpc1" = {
        vpc_id = "vpc-123456789",
        gwlbe_subnet_ids = [
          "subnet-123456789",
          "subnet-123456789"
        ]
        route_tables = {
          igw_inbound = {
            routes = {
              az1 = {
                destination_cidr_block = "10.1.1.0/24"
                gwlbe_subnet_id        = "subnet-123456789"
              },
              az2 = {
                destination_cidr_block = "10.1.2.0/24"
                gwlbe_subnet_id        = "subnet-123456788"
              },
            },
            rt_association_gateways = ["igw-123456789"]
          },
          gwlbe_outbound = {
            routes = {
              az1 = {
                destination_cidr_block = "0.0.0.0/0"
                gateway_id        = "igw-123456789"
              }
            },
            rt_association_subnets = ["subnet-123456788", "subnet-123456789"]
          },
          pc_outbound_az1 = {
            routes = {
              az1 = {
                destination_cidr_block = "0.0.0.0/0"
                gwlbe_subnet_id        = "subnet-123456789"
              }
            },
            existing_rt = {
              id = "rtb-123456789"
            }
          },
          pc_outbound_az2 = {
            routes = {
              az1 = {
                destination_cidr_block = "0.0.0.0/0"
                gwlbe_subnet_id        = "subnet-123456788"
              }
            },
            existing_rt = {
              id = "rtb-123456788"
            }
          },
        }
      }
    }
    ```
  EOF
  type        = any
  default     = {}
  validation {
    condition = var.spk_vpc == null ? true : alltrue([
      for k, v in var.spk_vpc : alltrue([
        for sk, sv in v : contains([
          "vpc_id",
          "gwlbe_subnet_ids",
          "route_tables",
          "vpc_cidr_block",
        "availability_zones"], sk)
      ])
    ])
    error_message = "One or more argument(s) can not be identified, available options: vpc_id, gwlbe_subnet_ids, route_tables (create_spk_vpc = false), vpc_cidr_block, availability_zones (create_spk_vpc = true)."
  }
}

## Transit Gateway (optional)
variable "enable_tgw" {
  description = <<-EOF
    Transit Gateway switch. Default is false.
    - false : no TGW resources are created. Spoke VPCs reach the GWLB through GWLB Endpoints in the spoke VPC (variable spk_vpc).
    - true  : create the TGW, the TGW attachment of the security VPC, the tgw_attachment_/gwlbe_ subnets in the security VPC, the related route tables, and (optional) the spoke VPC attachments (variable tgw_spk_vpc).
    Note: if the variable subnets is set manually, it must contain the subnets named "tgw_attachment_<AZ>" and "gwlbe_<AZ>" when enable_tgw = true.
    EOF
  type        = bool
  default     = false
}

variable "tgw_name" {
  description = "Transit gateway name. Only used when enable_tgw = true."
  type        = string
  default     = "fgt-tgw"
}

variable "tgw_description" {
  description = "Description of the EC2 Transit Gateway. Only used when enable_tgw = true."
  type        = string
  default     = ""
}

variable "security_vpc_tgw_attachments" {
  description = <<-EOF
    Options of the security VPC attachment on the Transit Gateway. Only used when enable_tgw = true.
    Options:
        - appliance_mode_support                          : (Optional|string) enable/disable. Recommended "enable" so that a flow uses the same AZ in both directions.
        - dns_support                                     : (Optional|string) enable/disable. Default: enable.
        - ipv6_support                                    : (Optional|string) enable/disable. Default: disable.
        - transit_gateway_default_route_table_association : (Optional|bool) Default: true.
        - transit_gateway_default_route_table_propagation : (Optional|bool) Default: true.
    Example:
    ```
    security_vpc_tgw_attachments = {
        appliance_mode_support = "enable"
    }
    ```
    EOF
  type        = any
  default     = {}
  validation {
    condition = alltrue([
      for k, v in var.security_vpc_tgw_attachments : contains([
        "appliance_mode_support",
        "dns_support",
        "ipv6_support",
        "transit_gateway_default_route_table_association",
        "transit_gateway_default_route_table_propagation"
      ], k)
    ])
    error_message = "One or more argument(s) can not be identified, available options: appliance_mode_support, dns_support, ipv6_support, transit_gateway_default_route_table_association, transit_gateway_default_route_table_propagation."
  }
}

variable "tgw_spk_vpc" {
  description = <<-EOF
    Spoke VPCs to attach to the Transit Gateway. Only used when enable_tgw = true.
    The template creates a TGW attachment in the given subnets and a route table (0.0.0.0/0 -> TGW) associated with them.
    Options:
        - vpc_id           : (Required|string) Spoke VPC ID.
        - subnet_ids       : (Required|list)   Subnet IDs for the TGW attachment (and the route table association).
        - route_table_name : (Optional|string) Route table name. Default is "spkvpc-to-tgwa-<Spoke VPC name>".
    Example:
    ```
    tgw_spk_vpc = {
      "spk_vpc1" = {
        vpc_id     = "vpc-123456789"
        subnet_ids = ["subnet-123456789", "subnet-123456780"]
      }
    }
    ```
    EOF
  type        = any
  default     = {}
  validation {
    condition = alltrue([
      for k, v in var.tgw_spk_vpc : alltrue([
        for sk, sv in v : contains(["vpc_id", "subnet_ids", "route_table_name"], sk)
      ])
    ])
    error_message = "One or more argument(s) can not be identified, available options: vpc_id, subnet_ids, route_table_name."
  }
}

## Test servers
variable "create_test_servers" {
  description = <<-EOF
    Create one Ubuntu 24.04 test server with an EIP in the pc subnet of every spoke VPC created by the template.
    Requires create_spk_vpc = true. Spoke VPC n (sorted by name) uses AZ n mod <AZ count>.
    The servers use var.keypair and serve a test page on port 80.
    EOF
  type        = bool
  default     = false
}

variable "test_server_instance_type" {
  description = "Instance type of the test servers."
  type        = string
  default     = "t3.micro"
}

variable "test_server_ingress_cidrs" {
  description = "Source CIDRs allowed to reach the test servers on SSH (22), HTTP (80) and ICMP. All spoke CIDRs are always allowed."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "schedule_windows" {
  description = <<-EOF
    Time windows that scale the on-demand ASG with the same step as the CPU alarm (EventBridge Scheduler).
    Options:
        - start            : (Required|string) Window start, cron "min hour day-of-month month day-of-week", e.g. "0 9 * * MON-FRI".
        - end              : (Required|string) Window end, same format.
        - time_zone        : (Optional|string) Default "Asia/Shanghai".
        - scale_out_policy : (Required|string) Key in scale_policies executed at the window start (e.g. ChangeInCapacity +3).
        - hold_alarms      : (Optional|list) Keys in cloudwatch_alarms whose actions are disabled during the window
                             (the CPU scale-in alarm), so the instances added at the start are kept until the end.
    EOF
  type        = any
  default     = {}
  validation {
    condition = alltrue([
      for k, w in var.schedule_windows : alltrue([
        for sk, sv in w : contains(["start", "end", "time_zone", "scale_out_policy", "hold_alarms"], sk)
      ]) && length(split(" ", w.start)) == 5 && length(split(" ", w.end)) == 5
    ])
    error_message = "schedule_windows: options are start, end, time_zone, scale_out_policy, hold_alarms; start/end need 5 cron fields."
  }
}
