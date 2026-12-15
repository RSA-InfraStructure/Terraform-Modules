variable "name" {
  description = "Name prefix, e.g. rsa-staging."
  type        = string
}

variable "vpc_id" {
  description = "VPC ID."
  type        = string
}

variable "subnet_id" {
  description = "Subnet for the instance. It needs a route to the SSM service: a NAT gateway or VPC endpoints for ssm, ssmmessages and ec2messages (private subnet), or an internet gateway route with associate_public_ip_address = true (public subnet)."
  type        = string
}

variable "associate_public_ip_address" {
  description = "Give the instance a public IPv4 address so it reaches SSM through an internet gateway in a public subnet, without NAT or VPC endpoints. The security group still has no inbound rules. Costs about 3.65 USD a month for the address."
  type        = bool
  default     = false
}

variable "instance_type" {
  description = "Instance type. t4g.nano is enough for port forwarding."
  type        = string
  default     = "t4g.nano"
}

variable "database_port" {
  description = "Database port the bastion forwards to."
  type        = number
  default     = 5432
}

variable "database_security_group_ids" {
  description = "Security groups of the databases the bastion may reach. Also add the bastion's own security group to their allowed list."
  type        = list(string)
  default     = []
}

variable "tags" {
  description = "Tags applied to all resources."
  type        = map(string)
  default     = {}
}

variable "component" {
  description = "Component suffix used in resource names and the Name tag: <name>-<component>. The default keeps the existing names, so a second instance of this module in the same stack needs another value (for example egress-proxy)."
  type        = string
  default     = "bastion"

  validation {
    condition     = can(regex("^[a-z0-9-]+$", var.component))
    error_message = "component must be lower-case letters, digits and hyphens only."
  }
}

variable "ami_id" {
  description = "Pin an exact AMI id. When null, the newest image matching ami_name_pattern and ami_owner is used. The instance ignores later AMI changes either way."
  type        = string
  default     = null

  validation {
    condition     = var.ami_id == null || can(regex("^ami-[0-9a-f]{8,17}$", var.ami_id))
    error_message = "ami_id must look like ami-0123456789abcdef0."
  }
}

variable "ami_name_pattern" {
  description = "AMI name filter (wildcards allowed). The default is Amazon Linux 2023 arm64. The lookup also filters architecture = arm64, so use an arm64 image with the default instance type."
  type        = string
  default     = "al2023-ami-2023.*-arm64"
}

variable "ami_owner" {
  description = "Owner of the AMI: an account id or an alias such as amazon. For an Ubuntu image use the publisher's account id, found in the publisher's documentation."
  type        = string
  default     = "amazon"
}

variable "ssh_authorized_keys" {
  description = "SSH PUBLIC keys (ssh-ed25519 only) allowed to log in as ssh_user. Leave empty (default) for the normal SSM-only bastion. When set, user data creates a no-shell account that can only forward ports (ssh -N -D or -L), key-only, sshd on localhost, reached by SSH over SSM. Ubuntu images only (Ubuntu paths and service names). Changing the list replaces the instance. Public keys are not secrets, but never put a private key here."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for k in var.ssh_authorized_keys : can(regex("^ssh-ed25519 [A-Za-z0-9+/]+={0,3}( [^\\r\\n]*)?$", k))])
    error_message = "Every entry must be a single-line ssh-ed25519 PUBLIC key (ssh-ed25519 AAAA... [comment]). Other key types are not accepted."
  }
}

variable "ssh_user" {
  description = "Account created when ssh_authorized_keys is set. It is the only account sshd accepts."
  type        = string
  default     = "tunnel"

  validation {
    condition     = can(regex("^[a-z_][a-z0-9_-]{0,31}$", var.ssh_user)) && !contains(["root", "ubuntu", "ssm-user", "ec2-user"], var.ssh_user)
    error_message = "ssh_user must be a valid lower-case Linux user name and not root, ubuntu, ssm-user or ec2-user."
  }
}

variable "extra_egress_rules" {
  description = "Extra egress rules, keyed by a short name. Each has description, cidr_ipv4, port (1-65535) and optional protocol (tcp or udp, default tcp). Example: one provider address and port."
  type = map(object({
    description = string
    cidr_ipv4   = string
    port        = number
    protocol    = optional(string, "tcp")
  }))
  default = {}

  validation {
    condition     = alltrue([for r in values(var.extra_egress_rules) : can(cidrhost(r.cidr_ipv4, 0))])
    error_message = "Every cidr_ipv4 must be a valid IPv4 CIDR, for example 203.0.113.10/32."
  }

  validation {
    condition     = alltrue([for r in values(var.extra_egress_rules) : r.port >= 1 && r.port <= 65535 && floor(r.port) == r.port])
    error_message = "Every port must be a whole number from 1 to 65535."
  }

  validation {
    condition     = alltrue([for r in values(var.extra_egress_rules) : contains(["tcp", "udp"], r.protocol)])
    error_message = "protocol must be tcp or udp."
  }
}

variable "metadata_hop_limit" {
  description = "IMDS response hop limit (1-64). null (default) keeps the provider's value. Use 1 so containers or forwarded processes on the instance cannot reach the metadata service."
  type        = number
  default     = null

  validation {
    condition     = var.metadata_hop_limit == null || (try(var.metadata_hop_limit >= 1 && var.metadata_hop_limit <= 64, false))
    error_message = "metadata_hop_limit must be between 1 and 64, or null."
  }
}
