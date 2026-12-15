# Changelog

## ssm-bastion-v1.2.0

- Added inputs, all optional with defaults that reproduce v1.1.0: `component` (name suffix, default `bastion`), `ami_id`, `ami_name_pattern`, `ami_owner` (AMI selection, default Amazon Linux 2023 arm64), `ssh_authorized_keys` (ssh-ed25519 PUBLIC keys, default `[]`), `ssh_user` (default `tunnel`), `extra_egress_rules` (default `{}`), `metadata_hop_limit` (default `null`).
- Added outputs: `instance_arn`, `ami_id`, `private_ip`.
- New: when `ssh_authorized_keys` is set, user data (Ubuntu only) creates a no-shell, no-sudo, key-only account that can only forward ports, with sshd bound to localhost, for SSH carried over SSM. Changing the key list replaces the instance.
- Backward compatible: with no new input set, names, security group, user data and AMI lookup are unchanged, so v1.1.0 callers see no change in their plan. Prove it with a plan before bumping the pin.

## ssm-bastion-v1.1.0

- Added: `associate_public_ip_address` (bool, default `false`). Lets the bastion run in a public subnet and reach SSM through the internet gateway when there is no NAT or VPC endpoints. The security group still has no inbound rules.
- Backward compatible: the default keeps the previous behavior (no public IP), so v1.0.0 callers see no change in their plan.

## ssm-bastion-v1.0.0

- Initial release.
