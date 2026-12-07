# ============================================================
# Security VPC - Region 1
# ============================================================

data "aws_availability_zones" "region1" {
  provider = aws.region1
  state    = "available"
}

resource "aws_vpc" "security_r1" {
  provider             = aws.region1
  cidr_block           = var.vpc_config["region1"].security_vpc.cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "${var.project_name}-security-vpc-r1"
  }
}

# --- Internet Gateway ---
resource "aws_internet_gateway" "security_r1" {
  provider = aws.region1
  vpc_id   = aws_vpc.security_r1.id

  tags = {
    Name = "${var.project_name}-security-igw-r1"
  }
}

# --- Public Subnets (FortiGate port2 - WAN) ---
resource "aws_subnet" "security_public_r1" {
  provider          = aws.region1
  count             = 2
  vpc_id            = aws_vpc.security_r1.id
  cidr_block        = var.vpc_config["region1"].security_vpc.public_subnets[count.index]
  availability_zone = data.aws_availability_zones.region1.names[count.index]

  tags = {
    Name = "${var.project_name}-security-public-${count.index}-r1"
  }
}

# --- Private/Internal Subnets (FortiGate port3 - LAN/BGP) ---
resource "aws_subnet" "security_private_r1" {
  provider          = aws.region1
  count             = 2
  vpc_id            = aws_vpc.security_r1.id
  cidr_block        = var.vpc_config["region1"].security_vpc.private_subnets[count.index]
  availability_zone = data.aws_availability_zones.region1.names[count.index]

  tags = {
    Name = "${var.project_name}-security-private-${count.index}-r1"
  }
}

# --- Management Subnets (FortiGate port1 - MGMT) ---
resource "aws_subnet" "security_mgmt_r1" {
  provider          = aws.region1
  count             = 2
  vpc_id            = aws_vpc.security_r1.id
  cidr_block        = var.vpc_config["region1"].security_vpc.mgmt_subnets[count.index]
  availability_zone = data.aws_availability_zones.region1.names[count.index]

  tags = {
    Name = "${var.project_name}-security-mgmt-${count.index}-r1"
  }
}

# --- Core Network Subnets (Cloud WAN Attachment) ---
resource "aws_subnet" "security_core_r1" {
  provider          = aws.region1
  count             = 2
  vpc_id            = aws_vpc.security_r1.id
  cidr_block        = var.vpc_config["region1"].security_vpc.core_subnets[count.index]
  availability_zone = data.aws_availability_zones.region1.names[count.index]

  tags = {
    Name = "${var.project_name}-security-core-${count.index}-r1"
  }
}

# --- Route Tables ---
resource "aws_route_table" "security_public_r1" {
  provider = aws.region1
  vpc_id   = aws_vpc.security_r1.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.security_r1.id
  }

  tags = {
    Name = "${var.project_name}-security-public-rt-r1"
  }
}

resource "aws_route_table_association" "security_public_r1" {
  provider       = aws.region1
  count          = 2
  subnet_id      = aws_subnet.security_public_r1[count.index].id
  route_table_id = aws_route_table.security_public_r1.id
}

resource "aws_route_table" "security_private_r1" {
  provider = aws.region1
  vpc_id   = aws_vpc.security_r1.id

  route {
    cidr_block       = var.cloudwan_inside_cidr[0]
    core_network_arn = aws_networkmanager_core_network.this.arn
  }

  route {
    cidr_block       = var.vpc_config["region1"].prod_vpc.cidr
    core_network_arn = aws_networkmanager_core_network.this.arn
  }

  route {
    cidr_block       = var.vpc_config["region1"].dev_vpc.cidr
    core_network_arn = aws_networkmanager_core_network.this.arn
  }

  route {
    cidr_block       = var.vpc_config["region2"].security_vpc.cidr
    core_network_arn = aws_networkmanager_core_network.this.arn
  }

  route {
    cidr_block       = var.vpc_config["region2"].prod_vpc.cidr
    core_network_arn = aws_networkmanager_core_network.this.arn
  }

  route {
    cidr_block       = var.vpc_config["region2"].dev_vpc.cidr
    core_network_arn = aws_networkmanager_core_network.this.arn
  }

  tags = {
    Name = "${var.project_name}-security-private-rt-r1"
  }

  depends_on = [aws_networkmanager_vpc_attachment.security_r1]
}

resource "aws_route_table_association" "security_private_r1" {
  provider       = aws.region1
  count          = 2
  subnet_id      = aws_subnet.security_private_r1[count.index].id
  route_table_id = aws_route_table.security_private_r1.id
}

resource "aws_route_table" "security_mgmt_r1" {
  provider = aws.region1
  vpc_id   = aws_vpc.security_r1.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.security_r1.id
  }

  tags = {
    Name = "${var.project_name}-security-mgmt-rt-r1"
  }
}

resource "aws_route_table_association" "security_mgmt_r1" {
  provider       = aws.region1
  count          = 2
  subnet_id      = aws_subnet.security_mgmt_r1[count.index].id
  route_table_id = aws_route_table.security_mgmt_r1.id
}

# ============================================================
# Security VPC - Region 2
# ============================================================

data "aws_availability_zones" "region2" {
  provider = aws.region2
  state    = "available"
}

resource "aws_vpc" "security_r2" {
  provider             = aws.region2
  cidr_block           = var.vpc_config["region2"].security_vpc.cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "${var.project_name}-security-vpc-r2"
  }
}

resource "aws_internet_gateway" "security_r2" {
  provider = aws.region2
  vpc_id   = aws_vpc.security_r2.id

  tags = {
    Name = "${var.project_name}-security-igw-r2"
  }
}

resource "aws_subnet" "security_public_r2" {
  provider          = aws.region2
  count             = 2
  vpc_id            = aws_vpc.security_r2.id
  cidr_block        = var.vpc_config["region2"].security_vpc.public_subnets[count.index]
  availability_zone = data.aws_availability_zones.region2.names[count.index]

  tags = {
    Name = "${var.project_name}-security-public-${count.index}-r2"
  }
}

resource "aws_subnet" "security_private_r2" {
  provider          = aws.region2
  count             = 2
  vpc_id            = aws_vpc.security_r2.id
  cidr_block        = var.vpc_config["region2"].security_vpc.private_subnets[count.index]
  availability_zone = data.aws_availability_zones.region2.names[count.index]

  tags = {
    Name = "${var.project_name}-security-private-${count.index}-r2"
  }
}

resource "aws_subnet" "security_mgmt_r2" {
  provider          = aws.region2
  count             = 2
  vpc_id            = aws_vpc.security_r2.id
  cidr_block        = var.vpc_config["region2"].security_vpc.mgmt_subnets[count.index]
  availability_zone = data.aws_availability_zones.region2.names[count.index]

  tags = {
    Name = "${var.project_name}-security-mgmt-${count.index}-r2"
  }
}

resource "aws_subnet" "security_core_r2" {
  provider          = aws.region2
  count             = 2
  vpc_id            = aws_vpc.security_r2.id
  cidr_block        = var.vpc_config["region2"].security_vpc.core_subnets[count.index]
  availability_zone = data.aws_availability_zones.region2.names[count.index]

  tags = {
    Name = "${var.project_name}-security-core-${count.index}-r2"
  }
}

resource "aws_route_table" "security_public_r2" {
  provider = aws.region2
  vpc_id   = aws_vpc.security_r2.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.security_r2.id
  }

  tags = {
    Name = "${var.project_name}-security-public-rt-r2"
  }
}

resource "aws_route_table_association" "security_public_r2" {
  provider       = aws.region2
  count          = 2
  subnet_id      = aws_subnet.security_public_r2[count.index].id
  route_table_id = aws_route_table.security_public_r2.id
}

resource "aws_route_table" "security_private_r2" {
  provider = aws.region2
  vpc_id   = aws_vpc.security_r2.id

  route {
    cidr_block       = var.cloudwan_inside_cidr[0]
    core_network_arn = aws_networkmanager_core_network.this.arn
  }

  route {
    cidr_block       = var.vpc_config["region1"].security_vpc.cidr
    core_network_arn = aws_networkmanager_core_network.this.arn
  }

  route {
    cidr_block       = var.vpc_config["region1"].prod_vpc.cidr
    core_network_arn = aws_networkmanager_core_network.this.arn
  }

  route {
    cidr_block       = var.vpc_config["region1"].dev_vpc.cidr
    core_network_arn = aws_networkmanager_core_network.this.arn
  }

  route {
    cidr_block       = var.vpc_config["region2"].prod_vpc.cidr
    core_network_arn = aws_networkmanager_core_network.this.arn
  }

  route {
    cidr_block       = var.vpc_config["region2"].dev_vpc.cidr
    core_network_arn = aws_networkmanager_core_network.this.arn
  }

  tags = {
    Name = "${var.project_name}-security-private-rt-r2"
  }

  depends_on = [aws_networkmanager_vpc_attachment.security_r2]
}

resource "aws_route_table_association" "security_private_r2" {
  provider       = aws.region2
  count          = 2
  subnet_id      = aws_subnet.security_private_r2[count.index].id
  route_table_id = aws_route_table.security_private_r2.id
}

resource "aws_route_table" "security_mgmt_r2" {
  provider = aws.region2
  vpc_id   = aws_vpc.security_r2.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.security_r2.id
  }

  tags = {
    Name = "${var.project_name}-security-mgmt-rt-r2"
  }
}

resource "aws_route_table_association" "security_mgmt_r2" {
  provider       = aws.region2
  count          = 2
  subnet_id      = aws_subnet.security_mgmt_r2[count.index].id
  route_table_id = aws_route_table.security_mgmt_r2.id
}
