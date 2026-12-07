# ============================================================
# Terraform Provider Configuration
# ============================================================

terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

# Primary region provider
provider "aws" {
  region = var.regions["region1"].region
  alias  = "region1"
}

# Secondary region provider
provider "aws" {
  region = var.regions["region2"].region
  alias  = "region2"
}

# Default provider (for global resources like Cloud WAN)
provider "aws" {
  region = var.regions["region1"].region
}
