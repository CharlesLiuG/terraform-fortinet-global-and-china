# ============================================================
# Example terraform.tfvars
# Customize your deployment by modifying the values below
# ============================================================

project_name = "lg-cloudwan-fgt"

# --- Region Configuration ---
# Modify regions as needed
regions = {
  region1 = {
    region = "ap-southeast-1"
    azs    = []  # Auto-detect AZs
  }
  region2 = {
    region = "ap-northeast-1"
    azs    = []
  }
}

# --- VPC Network Configuration ---
# Customize CIDR blocks and subnets per region
vpc_config = {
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

# --- Cloud WAN ---
cloudwan_asn_ranges = ["64520-64525"]
cloudwan_inside_cidr = ["10.192.0.0/16"]
cloudwan_inside_cidr_per_region = {
  region1 = "10.192.0.0/24"
  region2 = "10.192.1.0/24"
}

# --- FortiGate Configuration ---
fortigate_instance_type = "c5.xlarge"
fortigate_bgp_asn       = 65515

# FortiGate AMI IDs (find from AWS Marketplace - BYOL or PAYG)
# IMPORTANT: FortiFlex requires BYOL AMI (FortiGate-VM64-AWS, NOT AWSONDEMAND)
fortigate_ami = {
  region1 = "ami-06081b4788006017f"  # Must be BYOL AMI for FortiFlex
  region2 = "ami-0bfe018b23b03115f"  # Must be BYOL AMI for FortiFlex
}

# EC2 Key Pairs (must already exist in respective regions)
key_pair_name = {
  region1 = "lg-vwan"  # e.g., "lg-vwan"
  region2 = "lg-vwan"  # e.g., "lg-vwan"
}

# --- FortiGate License ---
# Option 1: PAYG (Pay-As-You-Go) - No license needed
#fortigate_license_type = "payg"

# Option 2: BYOL (Bring Your Own License) - Provide license files
# fortigate_license_type = "byol"
# fortigate_license_files = {
#   active_r1  = "./licenses/FGT-Active-R1.lic"
#   passive_r1 = "./licenses/FGT-Passive-R1.lic"
#   active_r2  = "./licenses/FGT-Active-R2.lic"
#   passive_r2 = "./licenses/FGT-Passive-R2.lic"
# }

# Option 3: FortiFlex (FlexVM) - Provide tokens
  fortigate_license_type = "flex"
  fortigate_flex_tokens = {
    active_r1  = "7Exxxxxxxxxxxxxxxxxx"
    passive_r1 = "D7xxxxxxxxxxxxxxxxxx"
    active_r2  = "81xxxxxxxxxxxxxxxxxx"
    passive_r2 = "AFxxxxxxxxxxxxxxxxxx"
  }

# --- Security ---
admin_cidr     = "0.0.0.0/0"  # Restrict to your IP: "1.2.3.4/32"
admin_password = "Fortinet@123.com" # Leave empty to use EC2 instance-id as password
