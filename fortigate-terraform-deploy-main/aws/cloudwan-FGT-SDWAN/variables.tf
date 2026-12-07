# ============================================================
# Variables for AWS Cloud WAN + FortiGate SD-WAN Deployment
# ============================================================

# --- General ---
variable "project_name" {
  description = "Project name prefix for all resources"
  type        = string
  default     = "cloudwan-fgt"
}

# --- Region Configuration ---
variable "regions" {
  description = "Region configuration"
  type = map(object({
    region = string
    azs    = optional(list(string), [])  # Leave empty to auto-detect
  }))
  default = {
    region1 = {
      region = "us-west-1"
      azs    = []
    }
    region2 = {
      region = "eu-central-1"
      azs    = []
    }
  }
}

# --- Cloud WAN ---
variable "cloudwan_asn_ranges" {
  description = "ASN ranges for Cloud WAN Core Network"
  type        = list(string)
  default     = ["64520-64525"]
}

variable "cloudwan_inside_cidr" {
  description = "Inside CIDR blocks for tunnel-less BGP peering"
  type        = list(string)
  default     = ["10.192.0.0/16"]
}

variable "cloudwan_inside_cidr_per_region" {
  description = "Inside CIDR blocks per region for Cloud WAN edge locations"
  type        = map(string)
  default = {
    region1 = "10.192.0.0/24"
    region2 = "10.192.1.0/24"
  }
}

# --- VPC Network Configuration ---
variable "vpc_config" {
  description = "VPC CIDR and subnet configuration per region"
  type = map(object({
    security_vpc = object({
      cidr             = string
      public_subnets   = list(string)
      private_subnets  = list(string)
      ha_subnets       = list(string)
      mgmt_subnets     = list(string)
      core_subnets     = list(string)
    })
    prod_vpc = object({
      cidr            = string
      private_subnet  = string
      core_subnet     = string
    })
    dev_vpc = object({
      cidr            = string
      private_subnet  = string
      core_subnet     = string
    })
  }))
  default = {
    region1 = {
      security_vpc = {
        cidr             = "10.111.0.0/16"
        public_subnets   = ["10.111.0.0/24", "10.111.1.0/24"]
        private_subnets  = ["10.111.2.0/24", "10.111.3.0/24"]
        ha_subnets       = ["10.111.8.0/24", "10.111.9.0/24"]
        mgmt_subnets     = ["10.111.4.0/24", "10.111.5.0/24"]
        core_subnets     = ["10.111.6.0/24", "10.111.7.0/24"]
      }
      prod_vpc = {
        cidr            = "10.211.0.0/16"
        private_subnet  = "10.211.0.0/24"
        core_subnet     = "10.211.1.0/24"
      }
      dev_vpc = {
        cidr            = "10.221.0.0/16"
        private_subnet  = "10.221.0.0/24"
        core_subnet     = "10.221.1.0/24"
      }
    }
    region2 = {
      security_vpc = {
        cidr             = "10.112.0.0/16"
        public_subnets   = ["10.112.0.0/24", "10.112.1.0/24"]
        private_subnets  = ["10.112.2.0/24", "10.112.3.0/24"]
        ha_subnets       = ["10.112.8.0/24", "10.112.9.0/24"]
        mgmt_subnets     = ["10.112.4.0/24", "10.112.5.0/24"]
        core_subnets     = ["10.112.6.0/24", "10.112.7.0/24"]
      }
      prod_vpc = {
        cidr            = "10.212.0.0/16"
        private_subnet  = "10.212.0.0/24"
        core_subnet     = "10.212.1.0/24"
      }
      dev_vpc = {
        cidr            = "10.222.0.0/16"
        private_subnet  = "10.222.0.0/24"
        core_subnet     = "10.222.1.0/24"
      }
    }
  }
}

# --- FortiGate Configuration ---
variable "fortigate_instance_type" {
  description = "FortiGate EC2 instance type"
  type        = string
  default     = "c5.xlarge"
}

variable "fortigate_ami" {
  description = "FortiGate AMI ID per region (from AWS Marketplace)"
  type        = map(string)
  default = {
    region1 = ""  # Fill with your FortiGate AMI for region1
    region2 = ""  # Fill with your FortiGate AMI for region2
  }
}

variable "fortigate_bgp_asn" {
  description = "FortiGate BGP Autonomous System Number"
  type        = number
  default     = 65515
}

variable "key_pair_name" {
  description = "EC2 Key Pair name per region"
  type        = map(string)
  default = {
    region1 = ""
    region2 = ""
  }
}

# --- FortiGate License Configuration ---
variable "fortigate_license_type" {
  description = "FortiGate license type: 'byol' (license file), 'flex' (FlexVM/FortiFlex token), or 'payg' (on-demand, no license needed)"
  type        = string
  default     = "payg"

  validation {
    condition     = contains(["byol", "flex", "payg"], var.fortigate_license_type)
    error_message = "License type must be 'byol', 'flex', or 'payg'."
  }
}

variable "fortigate_license_files" {
  description = "License file paths for BYOL (one per FortiGate instance). Keys: active_r1, passive_r1, active_r2, passive_r2"
  type        = map(string)
  default = {
    active_r1  = ""  # e.g., "./licenses/FGT-Active-R1.lic"
    passive_r1 = ""  # e.g., "./licenses/FGT-Passive-R1.lic"
    active_r2  = ""  # e.g., "./licenses/FGT-Active-R2.lic"
    passive_r2 = ""  # e.g., "./licenses/FGT-Passive-R2.lic"
  }
}

variable "fortigate_flex_tokens" {
  description = "FortiFlex/FlexVM tokens for license activation (one per FortiGate instance). Keys: active_r1, passive_r1, active_r2, passive_r2"
  type        = map(string)
  default = {
    active_r1  = ""  # e.g., "A1B2C3D4E5F6G7H8"
    passive_r1 = ""
    active_r2  = ""
    passive_r2 = ""
  }
  sensitive = true
}

# --- Security ---
variable "admin_cidr" {
  description = "CIDR block allowed for FortiGate management access"
  type        = string
  default     = "0.0.0.0/0"
}

variable "admin_password" {
  description = "FortiGate admin password (leave empty to use instance-id as default)"
  type        = string
  default     = ""
  sensitive   = true
}
