# ============================================================
# Cloud WAN VPC Attachments
# ============================================================

# --- Security VPC Attachment - Region 1 ---
resource "aws_networkmanager_vpc_attachment" "security_r1" {
  core_network_id = aws_networkmanager_core_network.this.id
  vpc_arn         = aws_vpc.security_r1.arn
  subnet_arns     = aws_subnet.security_core_r1[*].arn

  options {
    appliance_mode_support = true
  }

  tags = {
    Name        = "${var.project_name}-security-attachment-r1"
    Environment = "Security"
  }

  depends_on = [aws_networkmanager_core_network_policy_attachment.this]
}

# --- Security VPC Attachment - Region 2 ---
resource "aws_networkmanager_vpc_attachment" "security_r2" {
  core_network_id = aws_networkmanager_core_network.this.id
  vpc_arn         = aws_vpc.security_r2.arn
  subnet_arns     = aws_subnet.security_core_r2[*].arn

  options {
    appliance_mode_support = true
  }

  tags = {
    Name        = "${var.project_name}-security-attachment-r2"
    Environment = "Security"
  }

  depends_on = [aws_networkmanager_core_network_policy_attachment.this]
}

# --- Production VPC Attachment - Region 1 ---
resource "aws_networkmanager_vpc_attachment" "prod_r1" {
  core_network_id = aws_networkmanager_core_network.this.id
  vpc_arn         = aws_vpc.prod_r1.arn
  subnet_arns     = [aws_subnet.prod_core_r1.arn]

  tags = {
    Name        = "${var.project_name}-prod-attachment-r1"
    Environment = "Production"
  }

  depends_on = [aws_networkmanager_core_network_policy_attachment.this]
}

# --- Production VPC Attachment - Region 2 ---
resource "aws_networkmanager_vpc_attachment" "prod_r2" {
  core_network_id = aws_networkmanager_core_network.this.id
  vpc_arn         = aws_vpc.prod_r2.arn
  subnet_arns     = [aws_subnet.prod_core_r2.arn]

  tags = {
    Name        = "${var.project_name}-prod-attachment-r2"
    Environment = "Production"
  }

  depends_on = [aws_networkmanager_core_network_policy_attachment.this]
}

# --- Development VPC Attachment - Region 1 ---
resource "aws_networkmanager_vpc_attachment" "dev_r1" {
  core_network_id = aws_networkmanager_core_network.this.id
  vpc_arn         = aws_vpc.dev_r1.arn
  subnet_arns     = [aws_subnet.dev_core_r1.arn]

  tags = {
    Name        = "${var.project_name}-dev-attachment-r1"
    Environment = "Development"
  }

  depends_on = [aws_networkmanager_core_network_policy_attachment.this]
}

# --- Development VPC Attachment - Region 2 ---
resource "aws_networkmanager_vpc_attachment" "dev_r2" {
  core_network_id = aws_networkmanager_core_network.this.id
  vpc_arn         = aws_vpc.dev_r2.arn
  subnet_arns     = [aws_subnet.dev_core_r2.arn]

  tags = {
    Name        = "${var.project_name}-dev-attachment-r2"
    Environment = "Development"
  }

  depends_on = [aws_networkmanager_core_network_policy_attachment.this]
}

# ============================================================
# Cloud WAN Connect Attachments (Tunnel-Less BGP Peering)
# ============================================================

# --- Connect Attachment - Region 1 ---
resource "aws_networkmanager_connect_attachment" "fgt_r1" {
  core_network_id         = aws_networkmanager_core_network.this.id
  transport_attachment_id  = aws_networkmanager_vpc_attachment.security_r1.id
  edge_location           = var.regions["region1"].region

  options {
    protocol = "NO_ENCAP"
  }

  tags = {
    Name        = "${var.project_name}-fgt-connect-r1"
    Environment = "Security"
  }

  depends_on = [aws_networkmanager_vpc_attachment.security_r1]
}

# --- Connect Peer - FortiGate Active - Region 1 ---
resource "aws_networkmanager_connect_peer" "fgt_active_r1" {
  connect_attachment_id = aws_networkmanager_connect_attachment.fgt_r1.id
  peer_address          = aws_network_interface.fgt_active_private_r1.private_ip
  subnet_arn            = aws_subnet.security_private_r1[0].arn

  tags = {
    Name = "${var.project_name}-fgt-active-peer-r1"
  }

  depends_on = [aws_networkmanager_connect_attachment.fgt_r1]
}

# --- Connect Peer - FortiGate Passive - Region 1 ---
resource "aws_networkmanager_connect_peer" "fgt_passive_r1" {
  connect_attachment_id = aws_networkmanager_connect_attachment.fgt_r1.id
  peer_address          = aws_network_interface.fgt_passive_private_r1.private_ip
  subnet_arn            = aws_subnet.security_private_r1[1].arn

  tags = {
    Name = "${var.project_name}-fgt-passive-peer-r1"
  }

  depends_on = [aws_networkmanager_connect_attachment.fgt_r1]
}

# --- Connect Attachment - Region 2 ---
resource "aws_networkmanager_connect_attachment" "fgt_r2" {
  core_network_id         = aws_networkmanager_core_network.this.id
  transport_attachment_id  = aws_networkmanager_vpc_attachment.security_r2.id
  edge_location           = var.regions["region2"].region

  options {
    protocol = "NO_ENCAP"
  }

  tags = {
    Name        = "${var.project_name}-fgt-connect-r2"
    Environment = "Security"
  }

  depends_on = [aws_networkmanager_vpc_attachment.security_r2]
}

# --- Connect Peer - FortiGate Active - Region 2 ---
resource "aws_networkmanager_connect_peer" "fgt_active_r2" {
  connect_attachment_id = aws_networkmanager_connect_attachment.fgt_r2.id
  peer_address          = aws_network_interface.fgt_active_private_r2.private_ip
  subnet_arn            = aws_subnet.security_private_r2[0].arn

  tags = {
    Name = "${var.project_name}-fgt-active-peer-r2"
  }

  depends_on = [aws_networkmanager_connect_attachment.fgt_r2]
}

# --- Connect Peer - FortiGate Passive - Region 2 ---
resource "aws_networkmanager_connect_peer" "fgt_passive_r2" {
  connect_attachment_id = aws_networkmanager_connect_attachment.fgt_r2.id
  peer_address          = aws_network_interface.fgt_passive_private_r2.private_ip
  subnet_arn            = aws_subnet.security_private_r2[1].arn

  tags = {
    Name = "${var.project_name}-fgt-passive-peer-r2"
  }

  depends_on = [aws_networkmanager_connect_attachment.fgt_r2]
}
