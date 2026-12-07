# ============================================================
# FortiGate HA Configuration
# - HA dedicated subnets (heartbeat/sync)
# - HA ENIs (port4)
# - IAM Role for HA failover (EIP/ENI migration)
# ============================================================

# ── HA Subnets ─────────────────────────────────────────────────────────────────

# Region 1
resource "aws_subnet" "security_ha_r1" {
  provider          = aws.region1
  count             = 2
  vpc_id            = aws_vpc.security_r1.id
  cidr_block        = var.vpc_config["region1"].security_vpc.ha_subnets[count.index]
  availability_zone = data.aws_availability_zones.region1.names[count.index]

  tags = {
    Name = "${var.project_name}-security-ha-${count.index}-r1"
  }
}

resource "aws_route_table_association" "security_ha_r1" {
  provider       = aws.region1
  count          = 2
  subnet_id      = aws_subnet.security_ha_r1[count.index].id
  route_table_id = aws_route_table.security_private_r1.id
}

# Region 2
resource "aws_subnet" "security_ha_r2" {
  provider          = aws.region2
  count             = 2
  vpc_id            = aws_vpc.security_r2.id
  cidr_block        = var.vpc_config["region2"].security_vpc.ha_subnets[count.index]
  availability_zone = data.aws_availability_zones.region2.names[count.index]

  tags = {
    Name = "${var.project_name}-security-ha-${count.index}-r2"
  }
}

resource "aws_route_table_association" "security_ha_r2" {
  provider       = aws.region2
  count          = 2
  subnet_id      = aws_subnet.security_ha_r2[count.index].id
  route_table_id = aws_route_table.security_private_r2.id
}

# ── HA Security Group ──────────────────────────────────────────────────────────

resource "aws_security_group" "fgt_ha_r1" {
  provider    = aws.region1
  name        = "${var.project_name}-fgt-ha-sg-r1"
  description = "FortiGate HA heartbeat and sync"
  vpc_id      = aws_vpc.security_r1.id

  ingress {
    from_port   = 703
    to_port     = 703
    protocol    = "udp"
    cidr_blocks = [var.vpc_config["region1"].security_vpc.cidr]
    description = "HA heartbeat"
  }

  ingress {
    from_port   = 702
    to_port     = 702
    protocol    = "tcp"
    cidr_blocks = [var.vpc_config["region1"].security_vpc.cidr]
    description = "HA session sync"
  }

  ingress {
    from_port   = 703
    to_port     = 703
    protocol    = "tcp"
    cidr_blocks = [var.vpc_config["region1"].security_vpc.cidr]
    description = "HA config sync"
  }

  ingress {
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
    cidr_blocks = [var.vpc_config["region1"].security_vpc.cidr]
    description = "ICMP"
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.project_name}-fgt-ha-sg-r1"
  }
}

resource "aws_security_group" "fgt_ha_r2" {
  provider    = aws.region2
  name        = "${var.project_name}-fgt-ha-sg-r2"
  description = "FortiGate HA heartbeat and sync"
  vpc_id      = aws_vpc.security_r2.id

  ingress {
    from_port   = 703
    to_port     = 703
    protocol    = "udp"
    cidr_blocks = [var.vpc_config["region2"].security_vpc.cidr]
    description = "HA heartbeat"
  }

  ingress {
    from_port   = 702
    to_port     = 702
    protocol    = "tcp"
    cidr_blocks = [var.vpc_config["region2"].security_vpc.cidr]
    description = "HA session sync"
  }

  ingress {
    from_port   = 703
    to_port     = 703
    protocol    = "tcp"
    cidr_blocks = [var.vpc_config["region2"].security_vpc.cidr]
    description = "HA config sync"
  }

  ingress {
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
    cidr_blocks = [var.vpc_config["region2"].security_vpc.cidr]
    description = "ICMP"
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.project_name}-fgt-ha-sg-r2"
  }
}

# ── HA ENIs (port4) ───────────────────────────────────────────────────────────

# Region 1
resource "aws_network_interface" "fgt_active_ha_r1" {
  provider          = aws.region1
  subnet_id         = aws_subnet.security_ha_r1[0].id
  security_groups   = [aws_security_group.fgt_ha_r1.id]
  source_dest_check = false

  tags = {
    Name = "${var.project_name}-fgt-active-ha-r1"
  }
}

resource "aws_network_interface" "fgt_passive_ha_r1" {
  provider          = aws.region1
  subnet_id         = aws_subnet.security_ha_r1[1].id
  security_groups   = [aws_security_group.fgt_ha_r1.id]
  source_dest_check = false

  tags = {
    Name = "${var.project_name}-fgt-passive-ha-r1"
  }
}

# Region 2
resource "aws_network_interface" "fgt_active_ha_r2" {
  provider          = aws.region2
  subnet_id         = aws_subnet.security_ha_r2[0].id
  security_groups   = [aws_security_group.fgt_ha_r2.id]
  source_dest_check = false

  tags = {
    Name = "${var.project_name}-fgt-active-ha-r2"
  }
}

resource "aws_network_interface" "fgt_passive_ha_r2" {
  provider          = aws.region2
  subnet_id         = aws_subnet.security_ha_r2[1].id
  security_groups   = [aws_security_group.fgt_ha_r2.id]
  source_dest_check = false

  tags = {
    Name = "${var.project_name}-fgt-passive-ha-r2"
  }
}

# ── IAM Role for HA Failover ──────────────────────────────────────────────────

resource "aws_iam_role" "fortigate_ha" {
  name = "${var.project_name}-fgt-ha-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })

  tags = {
    Name = "${var.project_name}-fgt-ha-role"
  }
}

resource "aws_iam_policy" "fortigate_ha" {
  name        = "${var.project_name}-fgt-ha-policy"
  description = "Allows FortiGate HA to manage EIPs and ENIs for failover"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "ec2:DescribeInstances",
          "ec2:DescribeInstanceStatus",
          "ec2:DescribeAddresses",
          "ec2:DescribeNetworkInterfaces",
          "ec2:DescribeNetworkInterfaceAttribute",
          "ec2:DescribeRouteTables",
        ]
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "ec2:AssociateAddress",
          "ec2:DisassociateAddress",
          "ec2:AssignPrivateIpAddresses",
          "ec2:UnassignPrivateIpAddresses",
          "ec2:ReplaceRoute",
          "ec2:CreateRoute",
          "ec2:DeleteRoute",
        ]
        Resource = "*"
      }
    ]
  })

  tags = {
    Name = "${var.project_name}-fgt-ha-policy"
  }
}

resource "aws_iam_role_policy_attachment" "fortigate_ha" {
  role       = aws_iam_role.fortigate_ha.name
  policy_arn = aws_iam_policy.fortigate_ha.arn
}

resource "aws_iam_instance_profile" "fortigate_ha" {
  name = "${var.project_name}-fgt-ha-profile"
  role = aws_iam_role.fortigate_ha.name

  tags = {
    Name = "${var.project_name}-fgt-ha-profile"
  }
}
