# ============================================================
# Test Instances - Spoke VPC Connectivity Testing
#
# Deploys one t3.micro Amazon Linux instance per spoke VPC
# (prod + dev × 2 regions = 4 instances total).
# Used for ping/SSH/traceroute verification of Cloud WAN routing.
# ============================================================

# --- AMI Data Sources ---
data "aws_ami" "amazon_linux_r1" {
  provider    = aws.region1
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023*-kernel-*-x86_64"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

data "aws_ami" "amazon_linux_r2" {
  provider    = aws.region2
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023*-kernel-*-x86_64"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# --- IAM Role for SSM (Session Manager access) ---
resource "aws_iam_role" "ssm_test" {
  name = "${var.project_name}-ssm-test-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })

  tags = {
    Name = "${var.project_name}-ssm-test-role"
  }
}

resource "aws_iam_role_policy_attachment" "ssm_test" {
  role       = aws_iam_role.ssm_test.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "ssm_test" {
  name = "${var.project_name}-ssm-test-profile"
  role = aws_iam_role.ssm_test.name

  tags = {
    Name = "${var.project_name}-ssm-test-profile"
  }
}

# ============================================================
# Security Groups - Allow ICMP + SSH from internal
# ============================================================

resource "aws_security_group" "test_r1_prod" {
  provider    = aws.region1
  name        = "${var.project_name}-test-sg-prod-r1"
  description = "Test instance - ICMP and SSH from internal"
  vpc_id      = aws_vpc.prod_r1.id

  ingress {
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
    cidr_blocks = ["10.0.0.0/8"]
    description = "ICMP from internal"
  }

  ingress {
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["10.0.0.0/8"]
    description = "SSH from internal"
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.project_name}-test-sg-prod-r1"
  }
}

resource "aws_security_group" "test_r1_dev" {
  provider    = aws.region1
  name        = "${var.project_name}-test-sg-dev-r1"
  description = "Test instance - ICMP and SSH from internal"
  vpc_id      = aws_vpc.dev_r1.id

  ingress {
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
    cidr_blocks = ["10.0.0.0/8"]
    description = "ICMP from internal"
  }

  ingress {
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["10.0.0.0/8"]
    description = "SSH from internal"
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.project_name}-test-sg-dev-r1"
  }
}

resource "aws_security_group" "test_r2_prod" {
  provider    = aws.region2
  name        = "${var.project_name}-test-sg-prod-r2"
  description = "Test instance - ICMP and SSH from internal"
  vpc_id      = aws_vpc.prod_r2.id

  ingress {
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
    cidr_blocks = ["10.0.0.0/8"]
    description = "ICMP from internal"
  }

  ingress {
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["10.0.0.0/8"]
    description = "SSH from internal"
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.project_name}-test-sg-prod-r2"
  }
}

resource "aws_security_group" "test_r2_dev" {
  provider    = aws.region2
  name        = "${var.project_name}-test-sg-dev-r2"
  description = "Test instance - ICMP and SSH from internal"
  vpc_id      = aws_vpc.dev_r2.id

  ingress {
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
    cidr_blocks = ["10.0.0.0/8"]
    description = "ICMP from internal"
  }

  ingress {
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["10.0.0.0/8"]
    description = "SSH from internal"
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.project_name}-test-sg-dev-r2"
  }
}

# ============================================================
# Test Instances
# ============================================================

# --- Region 1 Production ---
resource "aws_instance" "test_prod_r1" {
  provider               = aws.region1
  ami                    = data.aws_ami.amazon_linux_r1.id
  instance_type          = "t3.micro"
  subnet_id              = aws_subnet.prod_private_r1.id
  vpc_security_group_ids = [aws_security_group.test_r1_prod.id]
  iam_instance_profile   = aws_iam_instance_profile.ssm_test.name
  key_name               = var.key_pair_name["region1"]

  tags = {
    Name = "${var.project_name}-test-prod-r1"
  }
}

# --- Region 1 Development ---
resource "aws_instance" "test_dev_r1" {
  provider               = aws.region1
  ami                    = data.aws_ami.amazon_linux_r1.id
  instance_type          = "t3.micro"
  subnet_id              = aws_subnet.dev_private_r1.id
  vpc_security_group_ids = [aws_security_group.test_r1_dev.id]
  iam_instance_profile   = aws_iam_instance_profile.ssm_test.name
  key_name               = var.key_pair_name["region1"]

  tags = {
    Name = "${var.project_name}-test-dev-r1"
  }
}

# --- Region 2 Production ---
resource "aws_instance" "test_prod_r2" {
  provider               = aws.region2
  ami                    = data.aws_ami.amazon_linux_r2.id
  instance_type          = "t3.micro"
  subnet_id              = aws_subnet.prod_private_r2.id
  vpc_security_group_ids = [aws_security_group.test_r2_prod.id]
  iam_instance_profile   = aws_iam_instance_profile.ssm_test.name
  key_name               = var.key_pair_name["region2"]

  tags = {
    Name = "${var.project_name}-test-prod-r2"
  }
}

# --- Region 2 Development ---
resource "aws_instance" "test_dev_r2" {
  provider               = aws.region2
  ami                    = data.aws_ami.amazon_linux_r2.id
  instance_type          = "t3.micro"
  subnet_id              = aws_subnet.dev_private_r2.id
  vpc_security_group_ids = [aws_security_group.test_r2_dev.id]
  iam_instance_profile   = aws_iam_instance_profile.ssm_test.name
  key_name               = var.key_pair_name["region2"]

  tags = {
    Name = "${var.project_name}-test-dev-r2"
  }
}
