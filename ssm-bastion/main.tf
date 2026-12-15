locals {
  resource_name = "${var.name}-${var.component}"

  # SSH hardening is rendered only when keys are given. Existing callers pass
  # none, so user_data stays null and nothing changes for them.
  ssh_enabled = length(var.ssh_authorized_keys) > 0
  user_data = local.ssh_enabled ? templatefile("${path.module}/templates/ssh-tunnel.cloud-config.tftpl", {
    ssh_user            = var.ssh_user
    ssh_authorized_keys = var.ssh_authorized_keys
  }) : null

  ami_id = var.ami_id != null ? var.ami_id : data.aws_ami.al2023.id
}

################################################################################
# Instance profile
################################################################################

data "aws_iam_policy_document" "assume" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "this" {
  name               = local.resource_name
  assume_role_policy = data.aws_iam_policy_document.assume.json

  tags = var.tags
}

resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.this.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "this" {
  name = local.resource_name
  role = aws_iam_role.this.name

  tags = var.tags
}

################################################################################
# Network: no inbound rules at all
################################################################################

resource "aws_security_group" "this" {
  name = local.resource_name
  # Kept as is for every component: changing it would replace the security group.
  description = "SSM bastion for ${var.name}: no inbound access"
  vpc_id      = var.vpc_id

  tags = merge(var.tags, { Name = local.resource_name })
}

# The SSM agent talks to AWS over HTTPS.
#trivy:ignore:AVD-AWS-0104
resource "aws_vpc_security_group_egress_rule" "https" {
  security_group_id = aws_security_group.this.id
  description       = "HTTPS to the SSM service"
  cidr_ipv4         = "0.0.0.0/0"
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"
}

resource "aws_vpc_security_group_egress_rule" "database" {
  for_each = toset(var.database_security_group_ids)

  security_group_id            = aws_security_group.this.id
  description                  = "Database port to the database security group"
  referenced_security_group_id = each.value
  from_port                    = var.database_port
  to_port                      = var.database_port
  ip_protocol                  = "tcp"
}

# Optional extra egress, for example one provider IP and port. Needs no inbound rule
# because security groups are stateful.
resource "aws_vpc_security_group_egress_rule" "extra" {
  for_each = var.extra_egress_rules

  security_group_id = aws_security_group.this.id
  description       = each.value.description
  cidr_ipv4         = each.value.cidr_ipv4
  from_port         = each.value.port
  to_port           = each.value.port
  ip_protocol       = each.value.protocol
}

################################################################################
# Instance
################################################################################

# The name "al2023" is kept so the address does not change for existing callers.
# With the default inputs it is still Amazon Linux 2023 (arm64).
data "aws_ami" "al2023" {
  most_recent = true
  owners      = [var.ami_owner]

  filter {
    name   = "name"
    values = [var.ami_name_pattern]
  }

  filter {
    name   = "architecture"
    values = ["arm64"]
  }
}

resource "aws_instance" "this" {
  ami                         = local.ami_id
  instance_type               = var.instance_type
  subnet_id                   = var.subnet_id
  vpc_security_group_ids      = [aws_security_group.this.id]
  iam_instance_profile        = aws_iam_instance_profile.this.name
  associate_public_ip_address = var.associate_public_ip_address

  user_data = local.user_data
  # A changed key list replaces the instance so the new user data runs. False (the
  # provider default) when no keys are given.
  user_data_replace_on_change = local.ssh_enabled

  metadata_options {
    http_endpoint = "enabled"
    http_tokens   = "required"
    # null keeps the provider's own value (no diff for existing callers).
    http_put_response_hop_limit = var.metadata_hop_limit
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = 8
    encrypted   = true
  }

  tags = merge(var.tags, { Name = local.resource_name })

  lifecycle {
    # A newer AMI must not replace the instance on every plan.
    ignore_changes = [ami]
  }
}
