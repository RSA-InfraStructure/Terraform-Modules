# Offline checks with a mocked provider (no AWS access, nothing is created).
# They pin the default behaviour so existing callers (v1.1.0) see no change, and
# check the optional SSH hardening and the input validation.

mock_provider "aws" {}

override_data {
  target          = data.aws_ami.al2023
  override_during = plan
  values = {
    id = "ami-0123456789abcdef0"
  }
}

override_data {
  target          = data.aws_iam_policy_document.assume
  override_during = plan
  values = {
    json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
  }
}

variables {
  name      = "example-dev"
  vpc_id    = "vpc-0123456789abcdef0"
  subnet_id = "subnet-0123456789abcdef0"
}

run "defaults_match_v1_1_0" {
  command = plan

  assert {
    condition     = aws_iam_role.this.name == "example-dev-bastion" && aws_iam_instance_profile.this.name == "example-dev-bastion" && aws_security_group.this.name == "example-dev-bastion"
    error_message = "Default names must stay <name>-bastion."
  }

  assert {
    condition     = aws_security_group.this.description == "SSM bastion for example-dev: no inbound access"
    error_message = "Security group description must not change (it would replace the group)."
  }

  assert {
    condition     = aws_instance.this.tags["Name"] == "example-dev-bastion"
    error_message = "Name tag must stay <name>-bastion."
  }

  assert {
    condition     = aws_instance.this.user_data == null && aws_instance.this.user_data_replace_on_change == false
    error_message = "No user data and no replace-on-change by default."
  }

  assert {
    condition     = aws_instance.this.metadata_options[0].http_tokens == "required"
    error_message = "IMDSv2 must stay required. (The unset hop limit is a computed value, unknown in a mocked plan; see README.)"
  }

  assert {
    condition     = aws_instance.this.ami == "ami-0123456789abcdef0" && aws_instance.this.instance_type == "t4g.nano"
    error_message = "Default AMI lookup and instance type must be unchanged."
  }

  assert {
    condition     = length(aws_vpc_security_group_egress_rule.extra) == 0 && length(aws_vpc_security_group_egress_rule.database) == 0
    error_message = "No extra or database egress rules by default."
  }
}

run "ssh_hardening_when_keys_given" {
  command = plan

  variables {
    component           = "egress-proxy"
    ami_id              = "ami-0fedcba9876543210"
    metadata_hop_limit  = 1
    ssh_authorized_keys = ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExampleExampleExampleExampleExample0000 user-a"]
    extra_egress_rules = {
      rpc = { description = "Example RPC", cidr_ipv4 = "203.0.113.10/32", port = 8090 }
      apt = { description = "Package mirrors", cidr_ipv4 = "0.0.0.0/0", port = 80 }
    }
  }

  assert {
    condition     = aws_iam_role.this.name == "example-dev-egress-proxy" && aws_instance.this.tags["Name"] == "example-dev-egress-proxy"
    error_message = "component must change the names."
  }

  assert {
    condition     = aws_instance.this.ami == "ami-0fedcba9876543210" && aws_instance.this.user_data_replace_on_change == true
    error_message = "ami_id must win and key changes must replace the instance."
  }

  assert {
    condition = (
      strcontains(aws_instance.this.user_data, "AllowUsers tunnel") &&
      strcontains(aws_instance.this.user_data, "PasswordAuthentication no") &&
      strcontains(aws_instance.this.user_data, "PermitTTY no") &&
      strcontains(aws_instance.this.user_data, "ForceCommand /usr/sbin/nologin") &&
      strcontains(aws_instance.this.user_data, "ListenStream=127.0.0.1:22") &&
      strcontains(aws_instance.this.user_data, "AAAAC3NzaC1lZDI1NTE5AAAAIExample") &&
      !strcontains(aws_instance.this.user_data, "- default") &&
      !strcontains(aws_instance.this.user_data, "sudo")
    )
    error_message = "Rendered cloud-config is missing a hardening directive."
  }

  # v1.2.1: the first boot script must create /run/sshd before the config check and restart the socket.
  assert {
    condition = (
      strcontains(aws_instance.this.user_data, "mkdir -p /run/sshd") &&
      length(split("mkdir -p /run/sshd", aws_instance.this.user_data)[0]) < length(split("sshd -t", aws_instance.this.user_data)[0]) &&
      length(split("sshd -t", aws_instance.this.user_data)[0]) < length(split("systemctl daemon-reload", aws_instance.this.user_data)[0]) &&
      length(split("systemctl daemon-reload", aws_instance.this.user_data)[0]) < length(split("systemctl restart ssh.socket", aws_instance.this.user_data)[0]) &&
      strcontains(aws_instance.this.user_data, "systemctl try-restart ssh.service") &&
      strcontains(aws_instance.this.user_data, "set -eu") &&
      !strcontains(aws_instance.this.user_data, "|| true")
    )
    error_message = "runcmd must: create /run/sshd, run sshd -t, daemon-reload, restart ssh.socket, try-restart ssh.service, and not hide errors."
  }

  assert {
    condition     = length(aws_vpc_security_group_egress_rule.extra) == 2 && aws_instance.this.metadata_options[0].http_put_response_hop_limit == 1
    error_message = "Extra egress rules and hop limit must be applied."
  }
}

run "rsa_key_rejected" {
  command = plan

  variables {
    ssh_authorized_keys = ["ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQExample user-a"]
  }

  expect_failures = [var.ssh_authorized_keys]
}

run "private_key_rejected" {
  command = plan

  variables {
    ssh_authorized_keys = ["-----BEGIN OPENSSH PRIVATE KEY-----"]
  }

  expect_failures = [var.ssh_authorized_keys]
}

run "bad_egress_rule_rejected" {
  command = plan

  variables {
    extra_egress_rules = {
      bad = { description = "Bad", cidr_ipv4 = "not-a-cidr", port = 70000 }
    }
  }

  expect_failures = [var.extra_egress_rules]
}

run "privileged_ssh_user_rejected" {
  command = plan

  variables {
    ssh_user = "root"
  }

  expect_failures = [var.ssh_user]
}
