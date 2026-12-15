# ssm-bastion

A tiny EC2 instance that lets developers reach a private database through **SSM Session Manager port forwarding**. No inbound ports, no SSH keys, no VPN.

Optionally (v1.2.0) it can also act as a port-forwarding-only egress tunnel: SSH carried by SSM, with a dedicated no-shell account and ed25519 public keys (see "SSH egress tunnel" below). That mode is off unless `ssh_authorized_keys` is set.

## Built-in standards

- **No inbound rules** on its security group. Outbound is only HTTPS to the SSM service and the database port to the database security group (plus any `extra_egress_rules` the caller adds).
- IMDSv2 required, encrypted root volume, no public IP by default (`associate_public_ip_address = false`).
- Reachable only through SSM, so who may connect is controlled by IAM (`ssm:StartSession` permission), and sessions are logged by SSM.

## Usage

```hcl
module "bastion" {
  source = "git::https://github.com/RSA-InfraStructure/Terraform-Modules.git//ssm-bastion?ref=ssm-bastion-v1.2.0"

  name      = "rsa-staging"
  vpc_id    = module.network.vpc_id
  subnet_id = module.network.private_subnet_ids[0]

  # Public-subnet variant without NAT or endpoints: use
  # module.network.public_subnet_ids[0] and set
  # associate_public_ip_address = true (still no inbound ports).

  database_security_group_ids = [module.db.security_group_id]
}
```

Then add `module.bastion.security_group_id` to the database's `allowed_security_group_ids`.

## SSH egress tunnel (optional, Ubuntu only)

Use this when a developer must reach one external service that only accepts the NAT gateway's address. The instance sits in a private subnet behind the NAT, has no public IP and no inbound rule, and the developer opens `ssh -N -D` (or `-L`) to it through SSM. This is a documented exception to "no SSH keys": the keys are public keys, there is no shell and no EC2 key pair.

```hcl
module "egress_proxy" {
  source = "git::https://github.com/RSA-InfraStructure/Terraform-Modules.git//ssm-bastion?ref=ssm-bastion-v1.2.0"

  name      = "example-dev"
  component = "egress-proxy" # -> example-dev-egress-proxy, so it never clashes with a bastion
  vpc_id    = module.network.vpc_id
  subnet_id = module.network.private_subnet_ids[0]

  # Ubuntu 24.04 arm64. Look up the publisher's account id and name pattern yourself
  # (describe-images) and test them; or pin an exact image with ami_id.
  ami_owner        = "<publisher-account-id>"
  ami_name_pattern = "<ubuntu-24.04-arm64-image-name-pattern>*"

  # Public keys only, ssh-ed25519 only (placeholders below).
  ssh_authorized_keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExamplePlaceholderKeyOnly handle-a",
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExamplePlaceholderKeyOnly handle-b",
  ]

  metadata_hop_limit = 1

  extra_egress_rules = {
    provider_rpc = { description = "Example provider RPC", cidr_ipv4 = "203.0.113.10/32", port = 8090 }
    apt_http     = { description = "Package mirrors (plain HTTP)", cidr_ipv4 = "0.0.0.0/0", port = 80 }
  }

  tags = { access = "egress-proxy" }
}
```

What the user data sets up (rendered from `templates/ssh-tunnel.cloud-config.tftpl`):

- One account (`ssh_user`, default `tunnel`) with shell `/usr/sbin/nologin`, locked password, no sudo, no extra groups. The image's default user is not created.
- sshd: public key only, `AllowUsers <ssh_user>`, no root, `PermitTTY no`, `ForceCommand /usr/sbin/nologin`, `AllowTcpForwarding yes` (needed for `-D` and `-L`), no agent or X11 forwarding, no tunnel devices, `MaxAuthTries 3`, `LogLevel VERBOSE`. Settings go in `/etc/ssh/sshd_config.d/00-tunnel.conf` (`00-` so they win).
- sshd listens on localhost only, including the `ssh.socket` override that Ubuntu 24.04 needs because socket activation ignores `ListenAddress`. Nothing is reachable except through SSM.
- No packages are installed at boot. Keep the instance patched by allowing port 80 egress for the Ubuntu mirrors (as in the example) or by replacing it.

Client side (placeholders):

```
Host egress
  HostName <instance-id>
  User tunnel
  IdentityFile ~/.ssh/<private-key-file>
  IdentitiesOnly yes
  ProxyCommand aws ssm start-session --target %h --document-name AWS-StartSSHSession --parameters portNumber=%p --profile <profile> --region <region>
```

```
ssh -N -D 127.0.0.1:1080 egress
```

Trade-offs to know about:

- Anyone allowed `ssm:StartSession` on the instance can still open a normal SSM shell (as `ssm-user`, which has sudo) and change sshd or `authorized_keys`. The SSH settings do not stop that. Limit `StartSession` on the instance with IAM (for example a tag-based Deny and the `instance_arn` output).
- Port 80 egress to `0.0.0.0/0` (apt) and 443 to `0.0.0.0/0` (SSM) mean the allow-listed address can reach any web host. The no-shell account limits who can use that.
- A changed `ssh_authorized_keys` list replaces the instance (`user_data_replace_on_change`), so the instance id and host key change.
- Plain-HTTP destinations are not encrypted between the NAT and the destination; the SSH tunnel only protects the laptop-to-instance hop.
- Not verified by this module on a real instance until first use: the AMI name pattern, SSM agent packaging, `ssh.socket` handling, and `ForceCommand` together with `-N -D`. Test on the first instance.

### After apply, verify (SSH egress tunnel)

On the new instance (normal SSM shell, as the DevOps owner):

1. `cloud-init status --long` shows `status: done` (no `error`, no `scripts_user` failure).
2. `ss -tlnp | grep :22` shows sshd (or systemd) listening on `127.0.0.1:22` (and `[::1]:22`) and nothing on `0.0.0.0`.
3. From the laptop, `ssh -N -D 127.0.0.1:1080 egress` stays connected without hanging at the banner.
4. `curl --socks5-hostname 127.0.0.1:1080 https://api.ipify.org` prints the NAT public address.

Note (v1.2.1): the first-boot script creates `/run/sshd` before checking the sshd config and restarts `ssh.socket`. v1.2.0 skipped both on Ubuntu 24.04, so nothing listened on port 22; use v1.2.1 or later for the tunnel mode. The `ssh.socket` drop-in is kept on purpose: it is believed to duplicate what Ubuntu's generator derives from `ListenAddress`, but that was not proven.

## How a developer connects

```
aws ssm start-session --target <instance_id> \
  --document-name AWS-StartPortForwardingSessionToRemoteHost \
  --parameters host=<database address>,portNumber=5432,localPortNumber=5432
```

Then connect a database client to `localhost:5432`. Staging developers use the `db-staging-dev` group; prod uses the read-only group (IAM database authentication) described in `docs/standards.md`.

## Notes

- The subnet needs a path to SSM, in one of two ways:
  - Private subnet (default): a NAT gateway, or VPC endpoints for `ssm`, `ssmmessages` and `ec2messages` (the `network` module can create them with `interface_endpoints`).
  - Cheapest when there is no NAT: put the instance in a public subnet and set `associate_public_ip_address = true`. The instance reaches SSM through the internet gateway. The security group still has no inbound rules, so nothing can connect to it from the internet; access is only through SSM. The public IPv4 address costs about $3.65 a month, much less than three interface endpoints.
- Session logging to CloudWatch or S3 is an account-level SSM setting, not part of this module.
- The AMI is Amazon Linux 2023 (ARM) unless `ami_id` or `ami_name_pattern` and `ami_owner` are set. `ignore_changes = [ami]` keeps a new image from replacing the instance.
- Upgrading from v1.1.0: with none of the new inputs set the plan is unchanged. Run a plan before bumping the pin and expect no changes.

## Inputs

| Name | Description | Default |
|---|---|---|
| `name`, `vpc_id`, `subnet_id` | Identity and placement | required |
| `associate_public_ip_address` | Public IPv4 so a public subnet reaches SSM without NAT or endpoints (no inbound ports either way) | `false` |
| `instance_type` | Size | `t4g.nano` |
| `database_port` | Port to forward | `5432` |
| `database_security_group_ids` | Databases it may reach | `[]` |
| `component` | Suffix of resource names (`<name>-<component>`); use another value for a second instance in one stack | `bastion` |
| `ami_id` | Pin an exact AMI id | `null` |
| `ami_name_pattern`, `ami_owner` | AMI lookup (arm64) when `ami_id` is null | AL2023 pattern, `amazon` |
| `ssh_authorized_keys` | ssh-ed25519 PUBLIC keys; non-empty enables the SSH egress tunnel user data (Ubuntu only) | `[]` |
| `ssh_user` | Only account sshd accepts when keys are set | `tunnel` |
| `extra_egress_rules` | Map of `{description, cidr_ipv4, port, protocol = "tcp"}` extra egress rules | `{}` |
| `metadata_hop_limit` | IMDS hop limit, 1-64; `null` keeps the provider value | `null` |

## Outputs

`instance_id`, `security_group_id`, `role_arn`, `instance_arn`, `ami_id`, `private_ip`.

## Tests

`terraform test` (in this folder) runs offline checks with a mocked provider: the default names, security group description, user data, AMI lookup and extra rules match v1.1.0; the rendered cloud-config contains the hardening; invalid inputs are rejected. It cannot show the real plan diff against existing state, so run a plan in the calling stack before bumping the pin.

## Cost

About $3 a month for a `t4g.nano` running all day, plus about $3.65 for the public IPv4 address when `associate_public_ip_address = true`. Stop it when nobody needs it to save more.
