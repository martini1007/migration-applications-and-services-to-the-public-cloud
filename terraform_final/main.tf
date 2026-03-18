terraform {
  required_version = ">= 1.5"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  backend "s3" {
    bucket         = "tfstate-barmapol-jupyter"    
    key            = "envs/dev/jupyterhub.tfstate"  
    region         = "eu-central-1"
    dynamodb_table = "tfstate-locks"              
    encrypt        = true
  }
}



provider "aws" {
  region = var.region
  default_tags {
    tags = {
      Project     = var.project
      ManagedBy   = "terraform"
      Environment = "dev"
    }
  }
}


data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"] # Canonical

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"]
  }
}


locals {
  extra_tcp_ports_str       = [for p in var.extra_tcp_ports : tostring(p)]
}


data "aws_vpc" "default" {
  default = true
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
}


locals {
  default_public_subnet_id = data.aws_subnets.default.ids[0]
}


resource "aws_subnet" "private" {
  vpc_id                  = data.aws_vpc.default.id
  cidr_block              = var.private_cidr
  map_public_ip_on_launch = false
  availability_zone       = var.availability_zone
  tags = { Name = "${var.project}-private" }
}


resource "aws_eip" "nat" {
  count  = var.create_nat_gateway ? 1 : 0
  domain = "vpc"
  tags   = { Name = "${var.project}-nat-eip" }
}

resource "aws_nat_gateway" "this" {
  count         = var.create_nat_gateway ? 1 : 0
  allocation_id = aws_eip.nat[0].id
  subnet_id     = local.default_public_subnet_id
  tags          = { Name = "${var.project}-nat" }
  depends_on    = [aws_eip.nat]
}


resource "aws_route_table" "private" {
  vpc_id = data.aws_vpc.default.id
  tags   = { Name = "${var.project}-rt-private" }
}

resource "aws_route" "private_default" {
  count                  = var.create_nat_gateway ? 1 : 0
  route_table_id         = aws_route_table.private.id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.this[0].id
}

resource "aws_route_table_association" "private_assoc" {
  subnet_id      = aws_subnet.private.id
  route_table_id = aws_route_table.private.id
}


resource "aws_security_group" "sg" {
  name        = "${var.project}-sg"
  description = "Security Group for ${var.project}"
  vpc_id      = data.aws_vpc.default.id
}


resource "aws_security_group_rule" "ssh" {
  type              = "ingress"
  from_port         = 22
  to_port           = 22
  protocol          = "tcp"
  cidr_blocks       = [var.allowed_ssh_cidr]
  security_group_id = aws_security_group.sg.id
  description       = "SSH"
}


resource "aws_security_group_rule" "extra_tcp" {
  for_each          = toset(local.extra_tcp_ports_str)   # set(string)

  type              = "ingress"
  protocol          = "tcp"
  from_port         = tonumber(each.value)
  to_port           = tonumber(each.value)
  cidr_blocks       = ["0.0.0.0/0"]
  ipv6_cidr_blocks  = []
  security_group_id = aws_security_group.sg.id
  description       = "TCP ${each.value}"
}


resource "aws_security_group_rule" "http" {
  count             = var.open_http_ports ? 1 : 0
  type              = "ingress"
  protocol          = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_blocks       = ["0.0.0.0/0"]
  security_group_id = aws_security_group.sg.id
  description       = "HTTP 80"
}

resource "aws_security_group_rule" "https" {
  count             = var.open_http_ports ? 1 : 0
  type              = "ingress"
  protocol          = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_blocks       = ["0.0.0.0/0"]
  security_group_id = aws_security_group.sg.id
  description       = "HTTPS 443"
}


resource "aws_security_group_rule" "egress_all" {
  type              = "egress"
  from_port         = 0
  to_port           = 0
  protocol          = "-1"
  cidr_blocks       = ["0.0.0.0/0"]
  security_group_id = aws_security_group.sg.id
}


data "aws_iam_policy_document" "ec2_assume" {
  statement {
    effect = "Allow"
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
    actions = ["sts:AssumeRole"]
  }
}

resource "aws_iam_role" "ec2_role" {
  name               = "${var.project}-ec2-role"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
}

resource "aws_iam_role_policy_attachment" "ssm_core" {
  role       = aws_iam_role.ec2_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy_attachment" "ecr_read" {
  role       = aws_iam_role.ec2_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly"
}


data "aws_iam_policy_document" "s3_tailscale_state" {
  statement {
    effect  = "Allow"
    actions = ["s3:GetObject","s3:PutObject"]
    resources = length(var.tailscale_state_s3_bucket) > 0 && length(var.tailscale_state_s3_key) > 0 ? [
      "arn:aws:s3:::${var.tailscale_state_s3_bucket}/${var.tailscale_state_s3_key}"
    ] : []
  }
  statement {
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = length(var.tailscale_state_s3_bucket) > 0 ? ["arn:aws:s3:::${var.tailscale_state_s3_bucket}"] : []
    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = [var.tailscale_state_s3_key]
    }
  }
}


resource "aws_iam_policy" "s3_tailscale_state" {
  count  = length(var.tailscale_state_s3_bucket) > 0 && length(var.tailscale_state_s3_key) > 0 ? 1 : 0
  name   = "${var.project}-s3-tailscale-state"
  policy = data.aws_iam_policy_document.s3_tailscale_state.json
}

resource "aws_iam_role_policy_attachment" "s3_state_attach" {
  count      = length(var.tailscale_state_s3_bucket) > 0 && length(var.tailscale_state_s3_key) > 0 ? 1 : 0
  role       = aws_iam_role.ec2_role.name
  policy_arn = aws_iam_policy.s3_tailscale_state[0].arn
}

resource "aws_iam_instance_profile" "ec2_profile" {
  name = "${var.project}-instance-profile"
  role = aws_iam_role.ec2_role.name
}


resource "aws_key_pair" "ssh" {
  key_name   = "${var.project}-key"
  public_key = var.public_key
}


resource "aws_instance" "vm" {
  ami                         = data.aws_ami.ubuntu.id
  instance_type               = var.instance_type
  key_name                    = aws_key_pair.ssh.key_name
  subnet_id                   = aws_subnet.private.id
  availability_zone           = var.availability_zone
  associate_public_ip_address = false
  vpc_security_group_ids      = [aws_security_group.sg.id]
  iam_instance_profile        = aws_iam_instance_profile.ec2_profile.name
  monitoring                  = true

  user_data = templatefile("${path.module}/user_data.sh", {
    tailscale_authkey          = var.tailscale_authkey
    tailscale_hostname         = var.tailscale_hostname
    tailscale_tags             = join(",", var.tailscale_tags)
    tailscale_state_s3_bucket  = var.tailscale_state_s3_bucket
    tailscale_state_s3_key     = var.tailscale_state_s3_key
  })

  user_data_replace_on_change = true

  depends_on = [aws_route.private_default]

  root_block_device {
    volume_size = var.root_volume_size
    volume_type = "gp3"
    encrypted   = true
  }

  dynamic "instance_market_options" {
    for_each = var.use_spot ? [1] : []
    content {
      market_type = "spot"
      spot_options {
        instance_interruption_behavior = "stop"
      }
    }
  }

  tags = { Name = "${var.project}-vm" }
}

resource "aws_eip" "eip" {
  count    = var.enable_eip ? 1 : 0
  domain   = "vpc"
  instance = aws_instance.vm.id
  tags     = { Name = "${var.project}-eip" }
}

resource "aws_iam_policy" "ssm_send_commands" {
  name        = "${var.project}-ssm-send-commands"
  description = "Pozwala EC2 wysyłać i monitorować polecenia SSM"

  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Effect = "Allow",
        Action = [
          "ssm:SendCommand",
          "ssm:GetCommandInvocation",
          "ssm:ListCommands",
          "ssm:ListCommandInvocations"
        ],
        Resource = "*"
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "ssm_send_attach" {
  role       = aws_iam_role.ec2_role.name
  policy_arn = aws_iam_policy.ssm_send_commands.arn
}

data "aws_ebs_volumes" "existing_data_volumes" {
  filter {
    name   = "tag:Keep"
    values = ["true"]
  }

  filter {
    name   = "tag:Project"
    values = [var.project]
  }

  filter {
    name   = "status"
    values = ["available"]
  }
}

resource "aws_ebs_volume" "persistent_data" {
  count             = length(data.aws_ebs_volumes.existing_data_volumes.ids) == 0 ? 1 : 0
  availability_zone = var.availability_zone
  size              = 20
  type              = "gp3"
  encrypted         = true

  tags = {
    Name    = "${var.project}-data-volume"
    Project = var.project
    Keep    = "true"
  }

  lifecycle {
    prevent_destroy = true
  }
}

locals {
  data_volume_id = (
    length(data.aws_ebs_volumes.existing_data_volumes.ids) > 0
    ? data.aws_ebs_volumes.existing_data_volumes.ids[0]
    : aws_ebs_volume.persistent_data[0].id
  )
}


resource "aws_volume_attachment" "vm_data_attach" {
  device_name = "/dev/sdf"
  volume_id   = local.data_volume_id
  instance_id = aws_instance.vm.id
  force_detach = true
  skip_destroy = true
}


