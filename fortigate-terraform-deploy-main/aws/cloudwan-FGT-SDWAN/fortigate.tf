# ============================================================
# FortiGate-VM Instances - Dual Region Active/Passive HA
# Port Order: port1=public, port2=private, port3=HA, port4=mgmt
# ============================================================

# ── License Locals ─────────────────────────────────────────────────────────────

locals {
  # Read license files if BYOL
  license_content = {
    active_r1  = var.fortigate_license_type == "byol" && var.fortigate_license_files["active_r1"] != "" ? file(var.fortigate_license_files["active_r1"]) : ""
    passive_r1 = var.fortigate_license_type == "byol" && var.fortigate_license_files["passive_r1"] != "" ? file(var.fortigate_license_files["passive_r1"]) : ""
    active_r2  = var.fortigate_license_type == "byol" && var.fortigate_license_files["active_r2"] != "" ? file(var.fortigate_license_files["active_r2"]) : ""
    passive_r2 = var.fortigate_license_type == "byol" && var.fortigate_license_files["passive_r2"] != "" ? file(var.fortigate_license_files["passive_r2"]) : ""
  }

  # FlexVM tokens
  flex_tokens = {
    active_r1  = var.fortigate_license_type == "flex" ? var.fortigate_flex_tokens["active_r1"] : ""
    passive_r1 = var.fortigate_license_type == "flex" ? var.fortigate_flex_tokens["passive_r1"] : ""
    active_r2  = var.fortigate_license_type == "flex" ? var.fortigate_flex_tokens["active_r2"] : ""
    passive_r2 = var.fortigate_license_type == "flex" ? var.fortigate_flex_tokens["passive_r2"] : ""
  }
}

# ── Security Groups - Region 1 ────────────────────────────────────────────────

resource "aws_security_group" "fgt_r1" {
  provider    = aws.region1
  name        = "${var.project_name}-fgt-sg-r1"
  description = "FortiGate Security Group"
  vpc_id      = aws_vpc.security_r1.id

  ingress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["10.0.0.0/8"]
    description = "Allow all internal traffic"
  }

  ingress {
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = [var.admin_cidr]
    description = "HTTPS Management"
  }

  ingress {
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.admin_cidr]
    description = "SSH Management"
  }

  ingress {
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
    cidr_blocks = [var.admin_cidr]
    description = "ICMP Ping"
  }

  ingress {
    from_port   = 179
    to_port     = 179
    protocol    = "tcp"
    cidr_blocks = ["10.192.0.0/16"]
    description = "BGP from Cloud WAN"
  }

  ingress {
    from_port   = 8013
    to_port     = 8013
    protocol    = "tcp"
    cidr_blocks = [var.admin_cidr]
    description = "FGFM for FortiManager"
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.project_name}-fgt-sg-r1"
  }
}

# ── Security Groups - Region 2 ────────────────────────────────────────────────

resource "aws_security_group" "fgt_r2" {
  provider    = aws.region2
  name        = "${var.project_name}-fgt-sg-r2"
  description = "FortiGate Security Group"
  vpc_id      = aws_vpc.security_r2.id

  ingress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["10.0.0.0/8"]
    description = "Allow all internal traffic"
  }

  ingress {
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = [var.admin_cidr]
    description = "HTTPS Management"
  }

  ingress {
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.admin_cidr]
    description = "SSH Management"
  }

  ingress {
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
    cidr_blocks = [var.admin_cidr]
    description = "ICMP Ping"
  }

  ingress {
    from_port   = 179
    to_port     = 179
    protocol    = "tcp"
    cidr_blocks = ["10.192.0.0/16"]
    description = "BGP from Cloud WAN"
  }

  ingress {
    from_port   = 8013
    to_port     = 8013
    protocol    = "tcp"
    cidr_blocks = [var.admin_cidr]
    description = "FGFM for FortiManager"
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.project_name}-fgt-sg-r2"
  }
}

# ============================================================
# ENIs - Region 1
# ============================================================

# ── Active R1 ENIs ─────────────────────────────────────────────────────────────

# port1 - Public/WAN (device_index 0)
resource "aws_network_interface" "fgt_active_public_r1" {
  provider          = aws.region1
  subnet_id         = aws_subnet.security_public_r1[0].id
  security_groups   = [aws_security_group.fgt_r1.id]
  source_dest_check = false

  tags = {
    Name = "${var.project_name}-fgt-active-public-r1"
  }
}

# port2 - Private/LAN/BGP (device_index 1)
resource "aws_network_interface" "fgt_active_private_r1" {
  provider          = aws.region1
  subnet_id         = aws_subnet.security_private_r1[0].id
  security_groups   = [aws_security_group.fgt_r1.id]
  source_dest_check = false

  tags = {
    Name = "${var.project_name}-fgt-active-private-r1"
  }
}

# port3 - HA heartbeat (device_index 2) - Defined in ha.tf as aws_network_interface.fgt_active_ha_r1

# port4 - Management dedicated (device_index 3)
resource "aws_network_interface" "fgt_active_mgmt_r1" {
  provider          = aws.region1
  subnet_id         = aws_subnet.security_mgmt_r1[0].id
  security_groups   = [aws_security_group.fgt_r1.id]
  source_dest_check = false

  tags = {
    Name = "${var.project_name}-fgt-active-mgmt-r1"
  }
}

# ── Passive R1 ENIs ───────────────────────────────────────────────────────────

# port1 - Public/WAN (device_index 0)
resource "aws_network_interface" "fgt_passive_public_r1" {
  provider          = aws.region1
  subnet_id         = aws_subnet.security_public_r1[1].id
  security_groups   = [aws_security_group.fgt_r1.id]
  source_dest_check = false

  tags = {
    Name = "${var.project_name}-fgt-passive-public-r1"
  }
}

# port2 - Private/LAN/BGP (device_index 1)
resource "aws_network_interface" "fgt_passive_private_r1" {
  provider          = aws.region1
  subnet_id         = aws_subnet.security_private_r1[1].id
  security_groups   = [aws_security_group.fgt_r1.id]
  source_dest_check = false

  tags = {
    Name = "${var.project_name}-fgt-passive-private-r1"
  }
}

# port3 - HA heartbeat (device_index 2) - Defined in ha.tf as aws_network_interface.fgt_passive_ha_r1

# port4 - Management dedicated (device_index 3)
resource "aws_network_interface" "fgt_passive_mgmt_r1" {
  provider          = aws.region1
  subnet_id         = aws_subnet.security_mgmt_r1[1].id
  security_groups   = [aws_security_group.fgt_r1.id]
  source_dest_check = false

  tags = {
    Name = "${var.project_name}-fgt-passive-mgmt-r1"
  }
}

# ============================================================
# EIPs - Region 1
# ============================================================

# ── Active R1 EIPs ────────────────────────────────────────────────────────────

resource "aws_eip" "fgt_active_mgmt_r1" {
  provider = aws.region1
  domain   = "vpc"
  tags     = { Name = "${var.project_name}-fgt-active-mgmt-eip-r1" }
}

resource "aws_eip" "fgt_active_public_r1" {
  provider = aws.region1
  domain   = "vpc"
  tags     = { Name = "${var.project_name}-fgt-active-public-eip-r1" }
}

resource "aws_eip_association" "fgt_active_mgmt_r1" {
  provider             = aws.region1
  allocation_id        = aws_eip.fgt_active_mgmt_r1.id
  network_interface_id = aws_network_interface.fgt_active_mgmt_r1.id
}

resource "aws_eip_association" "fgt_active_public_r1" {
  provider             = aws.region1
  allocation_id        = aws_eip.fgt_active_public_r1.id
  network_interface_id = aws_network_interface.fgt_active_public_r1.id
}

# ── Passive R1 EIPs ───────────────────────────────────────────────────────────

resource "aws_eip" "fgt_passive_mgmt_r1" {
  provider = aws.region1
  domain   = "vpc"
  tags     = { Name = "${var.project_name}-fgt-passive-mgmt-eip-r1" }
}

resource "aws_eip" "fgt_passive_public_r1" {
  provider = aws.region1
  domain   = "vpc"
  tags     = { Name = "${var.project_name}-fgt-passive-public-eip-r1" }
}

resource "aws_eip_association" "fgt_passive_mgmt_r1" {
  provider             = aws.region1
  allocation_id        = aws_eip.fgt_passive_mgmt_r1.id
  network_interface_id = aws_network_interface.fgt_passive_mgmt_r1.id
}

resource "aws_eip_association" "fgt_passive_public_r1" {
  provider             = aws.region1
  allocation_id        = aws_eip.fgt_passive_public_r1.id
  network_interface_id = aws_network_interface.fgt_passive_public_r1.id
}

# ============================================================
# Instance - Active R1
# ============================================================

resource "aws_instance" "fgt_active_r1" {
  provider             = aws.region1
  ami                  = var.fortigate_ami["region1"]
  instance_type        = var.fortigate_instance_type
  key_name             = var.key_pair_name["region1"]
  iam_instance_profile = aws_iam_instance_profile.fortigate_ha.name

  # port1 - Public/WAN
  network_interface {
    network_interface_id = aws_network_interface.fgt_active_public_r1.id
    device_index         = 0
  }

  # port2 - Private/LAN/BGP
  network_interface {
    network_interface_id = aws_network_interface.fgt_active_private_r1.id
    device_index         = 1
  }

  # port3 - HA heartbeat (from ha.tf)
  network_interface {
    network_interface_id = aws_network_interface.fgt_active_ha_r1.id
    device_index         = 2
  }

  # port4 - Management dedicated
  network_interface {
    network_interface_id = aws_network_interface.fgt_active_mgmt_r1.id
    device_index         = 3
  }

  user_data_base64 = base64encode(templatefile("${path.module}/templates/fgt_config.tftpl", {
    hostname          = "FGT-Active-R1"
    admin_password    = var.admin_password
    port1_ip          = aws_network_interface.fgt_active_public_r1.private_ip
    port1_mask        = cidrnetmask(var.vpc_config["region1"].security_vpc.public_subnets[0])
    port1_gateway     = cidrhost(var.vpc_config["region1"].security_vpc.public_subnets[0], 1)
    port2_ip          = aws_network_interface.fgt_active_private_r1.private_ip
    port2_mask        = cidrnetmask(var.vpc_config["region1"].security_vpc.private_subnets[0])
    port2_gateway     = cidrhost(var.vpc_config["region1"].security_vpc.private_subnets[0], 1)
    port3_ip          = aws_network_interface.fgt_active_ha_r1.private_ip
    port3_mask        = cidrnetmask(var.vpc_config["region1"].security_vpc.ha_subnets[0])
    port3_gateway     = cidrhost(var.vpc_config["region1"].security_vpc.ha_subnets[0], 1)
    port4_ip          = aws_network_interface.fgt_active_mgmt_r1.private_ip
    port4_mask        = cidrnetmask(var.vpc_config["region1"].security_vpc.mgmt_subnets[0])
    port4_gateway     = cidrhost(var.vpc_config["region1"].security_vpc.mgmt_subnets[0], 1)
    bgp_asn           = aws_networkmanager_connect_peer.fgt_active_r1.configuration[0].bgp_configurations[0].core_network_asn
    router_id         = aws_network_interface.fgt_active_private_r1.private_ip
    cloudwan_peer_ip  = aws_networkmanager_connect_peer.fgt_active_r1.configuration[0].bgp_configurations[0].core_network_address
    cloudwan_peer_asn = aws_networkmanager_connect_peer.fgt_active_r1.configuration[0].bgp_configurations[0].core_network_asn
    advertise_cidr_1  = var.vpc_config["region1"].prod_vpc.cidr
    advertise_cidr_2  = var.vpc_config["region1"].dev_vpc.cidr
    ha_group_name     = "${var.project_name}-ha"
    ha_priority       = 255
    ha_peer_ip        = aws_network_interface.fgt_passive_ha_r1.private_ip
    ha_peer_subnet    = var.vpc_config["region1"].security_vpc.ha_subnets[1]
    ha_netmask        = "255.255.255.0"
    license_file      = local.license_content["active_r1"]
    flex_token        = local.flex_tokens["active_r1"]
  }))

  tags = {
    Name = "${var.project_name}-fgt-active-r1"
  }

  lifecycle {
    ignore_changes = [user_data_base64]
  }
}

# ============================================================
# Instance - Passive R1
# ============================================================

resource "aws_instance" "fgt_passive_r1" {
  provider             = aws.region1
  ami                  = var.fortigate_ami["region1"]
  instance_type        = var.fortigate_instance_type
  key_name             = var.key_pair_name["region1"]
  iam_instance_profile = aws_iam_instance_profile.fortigate_ha.name

  # port1 - Public/WAN
  network_interface {
    network_interface_id = aws_network_interface.fgt_passive_public_r1.id
    device_index         = 0
  }

  # port2 - Private/LAN/BGP
  network_interface {
    network_interface_id = aws_network_interface.fgt_passive_private_r1.id
    device_index         = 1
  }

  # port3 - HA heartbeat (from ha.tf)
  network_interface {
    network_interface_id = aws_network_interface.fgt_passive_ha_r1.id
    device_index         = 2
  }

  # port4 - Management dedicated
  network_interface {
    network_interface_id = aws_network_interface.fgt_passive_mgmt_r1.id
    device_index         = 3
  }

  user_data_base64 = base64encode(templatefile("${path.module}/templates/fgt_config.tftpl", {
    hostname          = "FGT-Passive-R1"
    admin_password    = var.admin_password
    port1_ip          = aws_network_interface.fgt_passive_public_r1.private_ip
    port1_mask        = cidrnetmask(var.vpc_config["region1"].security_vpc.public_subnets[1])
    port1_gateway     = cidrhost(var.vpc_config["region1"].security_vpc.public_subnets[1], 1)
    port2_ip          = aws_network_interface.fgt_passive_private_r1.private_ip
    port2_mask        = cidrnetmask(var.vpc_config["region1"].security_vpc.private_subnets[1])
    port2_gateway     = cidrhost(var.vpc_config["region1"].security_vpc.private_subnets[1], 1)
    port3_ip          = aws_network_interface.fgt_passive_ha_r1.private_ip
    port3_mask        = cidrnetmask(var.vpc_config["region1"].security_vpc.ha_subnets[1])
    port3_gateway     = cidrhost(var.vpc_config["region1"].security_vpc.ha_subnets[1], 1)
    port4_ip          = aws_network_interface.fgt_passive_mgmt_r1.private_ip
    port4_mask        = cidrnetmask(var.vpc_config["region1"].security_vpc.mgmt_subnets[1])
    port4_gateway     = cidrhost(var.vpc_config["region1"].security_vpc.mgmt_subnets[1], 1)
    bgp_asn           = aws_networkmanager_connect_peer.fgt_passive_r1.configuration[0].bgp_configurations[0].core_network_asn
    router_id         = aws_network_interface.fgt_passive_private_r1.private_ip
    cloudwan_peer_ip  = aws_networkmanager_connect_peer.fgt_passive_r1.configuration[0].bgp_configurations[0].core_network_address
    cloudwan_peer_asn = aws_networkmanager_connect_peer.fgt_passive_r1.configuration[0].bgp_configurations[0].core_network_asn
    advertise_cidr_1  = var.vpc_config["region1"].prod_vpc.cidr
    advertise_cidr_2  = var.vpc_config["region1"].dev_vpc.cidr
    ha_group_name     = "${var.project_name}-ha"
    ha_priority       = 100
    ha_peer_ip        = aws_network_interface.fgt_active_ha_r1.private_ip
    ha_peer_subnet    = var.vpc_config["region1"].security_vpc.ha_subnets[0]
    ha_netmask        = "255.255.255.0"
    license_file      = local.license_content["passive_r1"]
    flex_token        = local.flex_tokens["passive_r1"]
  }))

  tags = {
    Name = "${var.project_name}-fgt-passive-r1"
  }

  lifecycle {
    ignore_changes = [user_data_base64]
  }
}

# ============================================================
# ENIs - Region 2
# ============================================================

# ── Active R2 ENIs ─────────────────────────────────────────────────────────────

# port1 - Public/WAN (device_index 0)
resource "aws_network_interface" "fgt_active_public_r2" {
  provider          = aws.region2
  subnet_id         = aws_subnet.security_public_r2[0].id
  security_groups   = [aws_security_group.fgt_r2.id]
  source_dest_check = false

  tags = {
    Name = "${var.project_name}-fgt-active-public-r2"
  }
}

# port2 - Private/LAN/BGP (device_index 1)
resource "aws_network_interface" "fgt_active_private_r2" {
  provider          = aws.region2
  subnet_id         = aws_subnet.security_private_r2[0].id
  security_groups   = [aws_security_group.fgt_r2.id]
  source_dest_check = false

  tags = {
    Name = "${var.project_name}-fgt-active-private-r2"
  }
}

# port3 - HA heartbeat (device_index 2) - Defined in ha.tf as aws_network_interface.fgt_active_ha_r2

# port4 - Management dedicated (device_index 3)
resource "aws_network_interface" "fgt_active_mgmt_r2" {
  provider          = aws.region2
  subnet_id         = aws_subnet.security_mgmt_r2[0].id
  security_groups   = [aws_security_group.fgt_r2.id]
  source_dest_check = false

  tags = {
    Name = "${var.project_name}-fgt-active-mgmt-r2"
  }
}

# ── Passive R2 ENIs ───────────────────────────────────────────────────────────

# port1 - Public/WAN (device_index 0)
resource "aws_network_interface" "fgt_passive_public_r2" {
  provider          = aws.region2
  subnet_id         = aws_subnet.security_public_r2[1].id
  security_groups   = [aws_security_group.fgt_r2.id]
  source_dest_check = false

  tags = {
    Name = "${var.project_name}-fgt-passive-public-r2"
  }
}

# port2 - Private/LAN/BGP (device_index 1)
resource "aws_network_interface" "fgt_passive_private_r2" {
  provider          = aws.region2
  subnet_id         = aws_subnet.security_private_r2[1].id
  security_groups   = [aws_security_group.fgt_r2.id]
  source_dest_check = false

  tags = {
    Name = "${var.project_name}-fgt-passive-private-r2"
  }
}

# port3 - HA heartbeat (device_index 2) - Defined in ha.tf as aws_network_interface.fgt_passive_ha_r2

# port4 - Management dedicated (device_index 3)
resource "aws_network_interface" "fgt_passive_mgmt_r2" {
  provider          = aws.region2
  subnet_id         = aws_subnet.security_mgmt_r2[1].id
  security_groups   = [aws_security_group.fgt_r2.id]
  source_dest_check = false

  tags = {
    Name = "${var.project_name}-fgt-passive-mgmt-r2"
  }
}

# ============================================================
# EIPs - Region 2
# ============================================================

# ── Active R2 EIPs ────────────────────────────────────────────────────────────

resource "aws_eip" "fgt_active_mgmt_r2" {
  provider = aws.region2
  domain   = "vpc"
  tags     = { Name = "${var.project_name}-fgt-active-mgmt-eip-r2" }
}

resource "aws_eip" "fgt_active_public_r2" {
  provider = aws.region2
  domain   = "vpc"
  tags     = { Name = "${var.project_name}-fgt-active-public-eip-r2" }
}

resource "aws_eip_association" "fgt_active_mgmt_r2" {
  provider             = aws.region2
  allocation_id        = aws_eip.fgt_active_mgmt_r2.id
  network_interface_id = aws_network_interface.fgt_active_mgmt_r2.id
}

resource "aws_eip_association" "fgt_active_public_r2" {
  provider             = aws.region2
  allocation_id        = aws_eip.fgt_active_public_r2.id
  network_interface_id = aws_network_interface.fgt_active_public_r2.id
}

# ── Passive R2 EIPs ───────────────────────────────────────────────────────────

resource "aws_eip" "fgt_passive_mgmt_r2" {
  provider = aws.region2
  domain   = "vpc"
  tags     = { Name = "${var.project_name}-fgt-passive-mgmt-eip-r2" }
}

resource "aws_eip" "fgt_passive_public_r2" {
  provider = aws.region2
  domain   = "vpc"
  tags     = { Name = "${var.project_name}-fgt-passive-public-eip-r2" }
}

resource "aws_eip_association" "fgt_passive_mgmt_r2" {
  provider             = aws.region2
  allocation_id        = aws_eip.fgt_passive_mgmt_r2.id
  network_interface_id = aws_network_interface.fgt_passive_mgmt_r2.id
}

resource "aws_eip_association" "fgt_passive_public_r2" {
  provider             = aws.region2
  allocation_id        = aws_eip.fgt_passive_public_r2.id
  network_interface_id = aws_network_interface.fgt_passive_public_r2.id
}

# ============================================================
# Instance - Active R2
# ============================================================

resource "aws_instance" "fgt_active_r2" {
  provider             = aws.region2
  ami                  = var.fortigate_ami["region2"]
  instance_type        = var.fortigate_instance_type
  key_name             = var.key_pair_name["region2"]
  iam_instance_profile = aws_iam_instance_profile.fortigate_ha.name

  # port1 - Public/WAN
  network_interface {
    network_interface_id = aws_network_interface.fgt_active_public_r2.id
    device_index         = 0
  }

  # port2 - Private/LAN/BGP
  network_interface {
    network_interface_id = aws_network_interface.fgt_active_private_r2.id
    device_index         = 1
  }

  # port3 - HA heartbeat (from ha.tf)
  network_interface {
    network_interface_id = aws_network_interface.fgt_active_ha_r2.id
    device_index         = 2
  }

  # port4 - Management dedicated
  network_interface {
    network_interface_id = aws_network_interface.fgt_active_mgmt_r2.id
    device_index         = 3
  }

  user_data_base64 = base64encode(templatefile("${path.module}/templates/fgt_config.tftpl", {
    hostname          = "FGT-Active-R2"
    admin_password    = var.admin_password
    port1_ip          = aws_network_interface.fgt_active_public_r2.private_ip
    port1_mask        = cidrnetmask(var.vpc_config["region2"].security_vpc.public_subnets[0])
    port1_gateway     = cidrhost(var.vpc_config["region2"].security_vpc.public_subnets[0], 1)
    port2_ip          = aws_network_interface.fgt_active_private_r2.private_ip
    port2_mask        = cidrnetmask(var.vpc_config["region2"].security_vpc.private_subnets[0])
    port2_gateway     = cidrhost(var.vpc_config["region2"].security_vpc.private_subnets[0], 1)
    port3_ip          = aws_network_interface.fgt_active_ha_r2.private_ip
    port3_mask        = cidrnetmask(var.vpc_config["region2"].security_vpc.ha_subnets[0])
    port3_gateway     = cidrhost(var.vpc_config["region2"].security_vpc.ha_subnets[0], 1)
    port4_ip          = aws_network_interface.fgt_active_mgmt_r2.private_ip
    port4_mask        = cidrnetmask(var.vpc_config["region2"].security_vpc.mgmt_subnets[0])
    port4_gateway     = cidrhost(var.vpc_config["region2"].security_vpc.mgmt_subnets[0], 1)
    bgp_asn           = aws_networkmanager_connect_peer.fgt_active_r2.configuration[0].bgp_configurations[0].core_network_asn
    router_id         = aws_network_interface.fgt_active_private_r2.private_ip
    cloudwan_peer_ip  = aws_networkmanager_connect_peer.fgt_active_r2.configuration[0].bgp_configurations[0].core_network_address
    cloudwan_peer_asn = aws_networkmanager_connect_peer.fgt_active_r2.configuration[0].bgp_configurations[0].core_network_asn
    advertise_cidr_1  = var.vpc_config["region2"].prod_vpc.cidr
    advertise_cidr_2  = var.vpc_config["region2"].dev_vpc.cidr
    ha_group_name     = "${var.project_name}-ha"
    ha_priority       = 255
    ha_peer_ip        = aws_network_interface.fgt_passive_ha_r2.private_ip
    ha_peer_subnet    = var.vpc_config["region2"].security_vpc.ha_subnets[1]
    ha_netmask        = "255.255.255.0"
    license_file      = local.license_content["active_r2"]
    flex_token        = local.flex_tokens["active_r2"]
  }))

  tags = {
    Name = "${var.project_name}-fgt-active-r2"
  }

  lifecycle {
    ignore_changes = [user_data_base64]
  }
}

# ============================================================
# Instance - Passive R2
# ============================================================

resource "aws_instance" "fgt_passive_r2" {
  provider             = aws.region2
  ami                  = var.fortigate_ami["region2"]
  instance_type        = var.fortigate_instance_type
  key_name             = var.key_pair_name["region2"]
  iam_instance_profile = aws_iam_instance_profile.fortigate_ha.name

  # port1 - Public/WAN
  network_interface {
    network_interface_id = aws_network_interface.fgt_passive_public_r2.id
    device_index         = 0
  }

  # port2 - Private/LAN/BGP
  network_interface {
    network_interface_id = aws_network_interface.fgt_passive_private_r2.id
    device_index         = 1
  }

  # port3 - HA heartbeat (from ha.tf)
  network_interface {
    network_interface_id = aws_network_interface.fgt_passive_ha_r2.id
    device_index         = 2
  }

  # port4 - Management dedicated
  network_interface {
    network_interface_id = aws_network_interface.fgt_passive_mgmt_r2.id
    device_index         = 3
  }

  user_data_base64 = base64encode(templatefile("${path.module}/templates/fgt_config.tftpl", {
    hostname          = "FGT-Passive-R2"
    admin_password    = var.admin_password
    port1_ip          = aws_network_interface.fgt_passive_public_r2.private_ip
    port1_mask        = cidrnetmask(var.vpc_config["region2"].security_vpc.public_subnets[1])
    port1_gateway     = cidrhost(var.vpc_config["region2"].security_vpc.public_subnets[1], 1)
    port2_ip          = aws_network_interface.fgt_passive_private_r2.private_ip
    port2_mask        = cidrnetmask(var.vpc_config["region2"].security_vpc.private_subnets[1])
    port2_gateway     = cidrhost(var.vpc_config["region2"].security_vpc.private_subnets[1], 1)
    port3_ip          = aws_network_interface.fgt_passive_ha_r2.private_ip
    port3_mask        = cidrnetmask(var.vpc_config["region2"].security_vpc.ha_subnets[1])
    port3_gateway     = cidrhost(var.vpc_config["region2"].security_vpc.ha_subnets[1], 1)
    port4_ip          = aws_network_interface.fgt_passive_mgmt_r2.private_ip
    port4_mask        = cidrnetmask(var.vpc_config["region2"].security_vpc.mgmt_subnets[1])
    port4_gateway     = cidrhost(var.vpc_config["region2"].security_vpc.mgmt_subnets[1], 1)
    bgp_asn           = aws_networkmanager_connect_peer.fgt_passive_r2.configuration[0].bgp_configurations[0].core_network_asn
    router_id         = aws_network_interface.fgt_passive_private_r2.private_ip
    cloudwan_peer_ip  = aws_networkmanager_connect_peer.fgt_passive_r2.configuration[0].bgp_configurations[0].core_network_address
    cloudwan_peer_asn = aws_networkmanager_connect_peer.fgt_passive_r2.configuration[0].bgp_configurations[0].core_network_asn
    advertise_cidr_1  = var.vpc_config["region2"].prod_vpc.cidr
    advertise_cidr_2  = var.vpc_config["region2"].dev_vpc.cidr
    ha_group_name     = "${var.project_name}-ha"
    ha_priority       = 100
    ha_peer_ip        = aws_network_interface.fgt_active_ha_r2.private_ip
    ha_peer_subnet    = var.vpc_config["region2"].security_vpc.ha_subnets[0]
    ha_netmask        = "255.255.255.0"
    license_file      = local.license_content["passive_r2"]
    flex_token        = local.flex_tokens["passive_r2"]
  }))

  tags = {
    Name = "${var.project_name}-fgt-passive-r2"
  }

  lifecycle {
    ignore_changes = [user_data_base64]
  }
}
