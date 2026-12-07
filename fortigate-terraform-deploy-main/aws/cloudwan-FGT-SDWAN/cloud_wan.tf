# ============================================================
# AWS Cloud WAN - Global Network and Core Network
# ============================================================

# --- Global Network ---
resource "aws_networkmanager_global_network" "this" {
  description = "${var.project_name} Global Network"

  tags = {
    Name = "${var.project_name}-global-network"
  }
}

# --- Core Network ---
resource "aws_networkmanager_core_network" "this" {
  global_network_id = aws_networkmanager_global_network.this.id
  description       = "${var.project_name} Core Network"

  tags = {
    Name = "${var.project_name}-core-network"
  }
}

# --- Core Network Policy ---
resource "aws_networkmanager_core_network_policy_attachment" "this" {
  core_network_id = aws_networkmanager_core_network.this.id
  policy_document = data.aws_networkmanager_core_network_policy_document.this.json
}

data "aws_networkmanager_core_network_policy_document" "this" {
  core_network_configuration {
    vpn_ecmp_support   = false
    asn_ranges         = var.cloudwan_asn_ranges
    inside_cidr_blocks = var.cloudwan_inside_cidr

    edge_locations {
      location           = var.regions["region1"].region
      inside_cidr_blocks = [var.cloudwan_inside_cidr_per_region["region1"]]
    }

    edge_locations {
      location           = var.regions["region2"].region
      inside_cidr_blocks = [var.cloudwan_inside_cidr_per_region["region2"]]
    }
  }

  # Security Segment
  segments {
    name                          = "Security"
    require_attachment_acceptance = false
  }

  # Production Segment
  segments {
    name                          = "Production"
    require_attachment_acceptance = false
  }

  # Development Segment
  segments {
    name                          = "Development"
    require_attachment_acceptance = false
  }

  # Segment Actions - Traffic Isolation & FortiGate Inspection
  # - Production and Development are fully isolated (no route sharing between them)
  # - Both share routes with Security only (FortiGate handles cross-region routing via BGP)
  # - Prod-to-Prod cross-region traffic goes through FortiGate (BGP advertised routes)
  # - Prod cannot reach Dev even if FortiGate policy allows it (no network path exists)

  # Security shares with Prod and Dev (FortiGate advertised routes visible in workload segments)
  segment_actions {
    action     = "share"
    mode       = "attachment-route"
    segment    = "Security"
    share_with = ["Production", "Development"]
  }

  # Production shares with Security only (FortiGate needs to know Prod prefixes for return routing)
  segment_actions {
    action     = "share"
    mode       = "attachment-route"
    segment    = "Production"
    share_with = ["Security"]
  }

  # Development shares with Security only (FortiGate needs to know Dev prefixes for return routing)
  segment_actions {
    action     = "share"
    mode       = "attachment-route"
    segment    = "Development"
    share_with = ["Security"]
  }

  # Attachment policies
  attachment_policies {
    rule_number     = 100
    condition_logic = "or"

    conditions {
      type     = "tag-value"
      operator = "equals"
      key      = "Environment"
      value    = "Security"
    }

    action {
      association_method = "constant"
      segment            = "Security"
    }
  }

  attachment_policies {
    rule_number     = 200
    condition_logic = "or"

    conditions {
      type     = "tag-value"
      operator = "equals"
      key      = "Environment"
      value    = "Production"
    }

    action {
      association_method = "constant"
      segment            = "Production"
    }
  }

  attachment_policies {
    rule_number     = 300
    condition_logic = "or"

    conditions {
      type     = "tag-value"
      operator = "equals"
      key      = "Environment"
      value    = "Development"
    }

    action {
      association_method = "constant"
      segment            = "Development"
    }
  }
}
