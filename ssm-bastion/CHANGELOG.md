# Changelog

## ssm-bastion-v1.2.1

- Fix: with `ssh_authorized_keys` set, SSH over SSM hung on a fresh Ubuntu 24.04 instance. Cause: the first-boot command checked the sshd config before the folder `/run/sshd` existed (normally created only when sshd starts, which socket activation delays), so the check failed and the rest of the chain never ran: systemd was not reloaded and `ssh.socket` was left "not functional until restarted", so nothing listened on port 22. Now the script creates `/run/sshd`, checks the config (a real config error still fails the step), reloads systemd, restarts `ssh.socket` and runs `try-restart` on `ssh.service`.
- No input, output, default or hardening setting changed. Callers that set no `ssh_authorized_keys` (user data stays `null`) see no change. Callers using keys get a new instance on the next apply after bumping the pin (user data changes and `user_data_replace_on_change` is on).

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
