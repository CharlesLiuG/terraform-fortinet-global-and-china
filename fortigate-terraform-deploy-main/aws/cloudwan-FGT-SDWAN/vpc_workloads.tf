# ============================================================
# Production & Development VPCs
# ============================================================

# --- Production VPC - Region 1 ---
resource "aws_vpc" "prod_r1" {
  provider             = aws.region1
  cidr_block           = var.vpc_config["region1"].prod_vpc.cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "${var.project_name}-prod-vpc-r1"
  }
}

resource "aws_subnet" "prod_private_r1" {
  provider          = aws.region1
  vpc_id            = aws_vpc.prod_r1.id
  cidr_block        = var.vpc_config["region1"].prod_vpc.private_subnet
  availability_zone = data.aws_availability_zones.region1.names[0]

  tags = {
    Name = "${var.project_name}-prod-private-r1"
  }
}

resource "aws_subnet" "prod_core_r1" {
  provider          = aws.region1
  vpc_id            = aws_vpc.prod_r1.id
  cidr_block        = var.vpc_config["region1"].prod_vpc.core_subnet
  availability_zone = data.aws_availability_zones.region1.names[0]

  tags = {
    Name = "${var.project_name}-prod-core-r1"
  }
}

resource "aws_route_table" "prod_private_r1" {
  provider = aws.region1
  vpc_id   = aws_vpc.prod_r1.id

  tags = {
    Name = "${var.project_name}-prod-private-rt-r1"
  }
}

resource "aws_route" "prod_cwan_r1" {
  provider               = aws.region1
  route_table_id         = aws_route_table.prod_private_r1.id
  destination_cidr_block = "0.0.0.0/0"
  core_network_arn       = aws_networkmanager_core_network.this.arn

  depends_on = [aws_networkmanager_vpc_attachment.prod_r1]
}

resource "aws_route_table_association" "prod_private_r1" {
  provider       = aws.region1
  subnet_id      = aws_subnet.prod_private_r1.id
  route_table_id = aws_route_table.prod_private_r1.id
}

# --- Production VPC - Region 2 ---
resource "aws_vpc" "prod_r2" {
  provider             = aws.region2
  cidr_block           = var.vpc_config["region2"].prod_vpc.cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "${var.project_name}-prod-vpc-r2"
  }
}

resource "aws_subnet" "prod_private_r2" {
  provider          = aws.region2
  vpc_id            = aws_vpc.prod_r2.id
  cidr_block        = var.vpc_config["region2"].prod_vpc.private_subnet
  availability_zone = data.aws_availability_zones.region2.names[0]

  tags = {
    Name = "${var.project_name}-prod-private-r2"
  }
}

resource "aws_subnet" "prod_core_r2" {
  provider          = aws.region2
  vpc_id            = aws_vpc.prod_r2.id
  cidr_block        = var.vpc_config["region2"].prod_vpc.core_subnet
  availability_zone = data.aws_availability_zones.region2.names[0]

  tags = {
    Name = "${var.project_name}-prod-core-r2"
  }
}

resource "aws_route_table" "prod_private_r2" {
  provider = aws.region2
  vpc_id   = aws_vpc.prod_r2.id

  tags = {
    Name = "${var.project_name}-prod-private-rt-r2"
  }
}

resource "aws_route" "prod_cwan_r2" {
  provider               = aws.region2
  route_table_id         = aws_route_table.prod_private_r2.id
  destination_cidr_block = "0.0.0.0/0"
  core_network_arn       = aws_networkmanager_core_network.this.arn

  depends_on = [aws_networkmanager_vpc_attachment.prod_r2]
}

resource "aws_route_table_association" "prod_private_r2" {
  provider       = aws.region2
  subnet_id      = aws_subnet.prod_private_r2.id
  route_table_id = aws_route_table.prod_private_r2.id
}

# --- Development VPC - Region 1 ---
resource "aws_vpc" "dev_r1" {
  provider             = aws.region1
  cidr_block           = var.vpc_config["region1"].dev_vpc.cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "${var.project_name}-dev-vpc-r1"
  }
}

resource "aws_subnet" "dev_private_r1" {
  provider          = aws.region1
  vpc_id            = aws_vpc.dev_r1.id
  cidr_block        = var.vpc_config["region1"].dev_vpc.private_subnet
  availability_zone = data.aws_availability_zones.region1.names[0]

  tags = {
    Name = "${var.project_name}-dev-private-r1"
  }
}

resource "aws_subnet" "dev_core_r1" {
  provider          = aws.region1
  vpc_id            = aws_vpc.dev_r1.id
  cidr_block        = var.vpc_config["region1"].dev_vpc.core_subnet
  availability_zone = data.aws_availability_zones.region1.names[0]

  tags = {
    Name = "${var.project_name}-dev-core-r1"
  }
}

resource "aws_route_table" "dev_private_r1" {
  provider = aws.region1
  vpc_id   = aws_vpc.dev_r1.id

  tags = {
    Name = "${var.project_name}-dev-private-rt-r1"
  }
}

resource "aws_route" "dev_cwan_r1" {
  provider               = aws.region1
  route_table_id         = aws_route_table.dev_private_r1.id
  destination_cidr_block = "0.0.0.0/0"
  core_network_arn       = aws_networkmanager_core_network.this.arn

  depends_on = [aws_networkmanager_vpc_attachment.dev_r1]
}

resource "aws_route_table_association" "dev_private_r1" {
  provider       = aws.region1
  subnet_id      = aws_subnet.dev_private_r1.id
  route_table_id = aws_route_table.dev_private_r1.id
}

# --- Development VPC - Region 2 ---
resource "aws_vpc" "dev_r2" {
  provider             = aws.region2
  cidr_block           = var.vpc_config["region2"].dev_vpc.cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "${var.project_name}-dev-vpc-r2"
  }
}

resource "aws_subnet" "dev_private_r2" {
  provider          = aws.region2
  vpc_id            = aws_vpc.dev_r2.id
  cidr_block        = var.vpc_config["region2"].dev_vpc.private_subnet
  availability_zone = data.aws_availability_zones.region2.names[0]

  tags = {
    Name = "${var.project_name}-dev-private-r2"
  }
}

resource "aws_subnet" "dev_core_r2" {
  provider          = aws.region2
  vpc_id            = aws_vpc.dev_r2.id
  cidr_block        = var.vpc_config["region2"].dev_vpc.core_subnet
  availability_zone = data.aws_availability_zones.region2.names[0]

  tags = {
    Name = "${var.project_name}-dev-core-r2"
  }
}

resource "aws_route_table" "dev_private_r2" {
  provider = aws.region2
  vpc_id   = aws_vpc.dev_r2.id

  tags = {
    Name = "${var.project_name}-dev-private-rt-r2"
  }
}

resource "aws_route" "dev_cwan_r2" {
  provider               = aws.region2
  route_table_id         = aws_route_table.dev_private_r2.id
  destination_cidr_block = "0.0.0.0/0"
  core_network_arn       = aws_networkmanager_core_network.this.arn

  depends_on = [aws_networkmanager_vpc_attachment.dev_r2]
}

resource "aws_route_table_association" "dev_private_r2" {
  provider       = aws.region2
  subnet_id      = aws_subnet.dev_private_r2.id
  route_table_id = aws_route_table.dev_private_r2.id
}
