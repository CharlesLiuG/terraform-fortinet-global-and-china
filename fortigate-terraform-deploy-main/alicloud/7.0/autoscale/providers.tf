terraform {
  required_version = ">= 1.4"
  required_providers {
    alicloud = {
      source  = "aliyun/alicloud"
      version = ">= 1.210.0"
    }
    random = {
      source  = "hashicorp/random"
      version = ">= 3.5.0"
    }
    template = {
      source  = "hashicorp/template"
      version = ">= 2.2.0"
    }
  }
}

provider "alicloud" {
  region = var.region
}
