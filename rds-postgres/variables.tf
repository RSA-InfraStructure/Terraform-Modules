variable "name" {
  description = "Name prefix and instance identifier, e.g. rsa-staging-db."
  type        = string
}

variable "vpc_id" {
  description = "VPC ID."
  type        = string
}

variable "subnet_ids" {
  description = "Subnets for the database: the isolated subnets (at least two AZs)."
  type        = list(string)

  validation {
    condition     = length(var.subnet_ids) >= 2
    error_message = "A DB subnet group needs subnets in at least two Availability Zones."
  }
}

variable "allowed_security_group_ids" {
  description = "Security groups allowed to connect on the database port (the ECS services, the bastion)."
  type        = list(string)
  default     = []
}

variable "engine_version" {
  description = "PostgreSQL version, for example 16 or 16.4. A major-only value follows the newest minor."
  type        = string
  default     = "16"
}

variable "instance_class" {
  description = "Instance class. db.t4g.micro is the cheapest sensible size."
  type        = string
  default     = "db.t4g.micro"
}

variable "allocated_storage" {
  description = "Initial storage in GiB (gp3)."
  type        = number
  default     = 20
}

variable "max_allocated_storage" {
  description = "Storage autoscaling limit in GiB. Set 0 to turn autoscaling off."
  type        = number
  default     = 100
}

variable "multi_az" {
  description = "Run a standby in a second AZ (doubles the instance cost). Use for prod only if the budget allows."
  type        = bool
  default     = false
}

variable "master_username" {
  description = "Master user name. The password is generated and kept in Secrets Manager by RDS; it is never an input."
  type        = string
  default     = "dbadmin"
}

variable "backup_retention_days" {
  description = "Days of automated backups (0 turns them off)."
  type        = number
  default     = 7
}

variable "deletion_protection" {
  description = "Prevent the instance from being deleted."
  type        = bool
  default     = true
}

variable "skip_final_snapshot" {
  description = "Skip the final snapshot on deletion. Keep false for anything with data."
  type        = bool
  default     = false
}

variable "kms_key_id" {
  description = "KMS key ARN for storage encryption. Null uses the AWS managed RDS key."
  type        = string
  default     = null
}

variable "master_user_secret_kms_key_id" {
  description = "KMS key ARN for the generated master password in Secrets Manager. Null uses the AWS managed Secrets Manager key."
  type        = string
  default     = null
}

variable "apply_immediately" {
  description = "Apply changes immediately instead of in the maintenance window."
  type        = bool
  default     = false
}

variable "port" {
  description = "Database port."
  type        = number
  default     = 5432
}

variable "tags" {
  description = "Tags applied to all resources."
  type        = map(string)
  default     = {}
}

################################################################################
# Production hardening (all optional; defaults keep the previous behaviour)
################################################################################

variable "performance_insights_enabled" {
  description = "Turn on Performance Insights (encrypted with kms_key_id when set). The 7-day retention is free."
  type        = bool
  default     = false
}

variable "performance_insights_retention_days" {
  description = "Performance Insights retention in days: 7, 731, or a multiple of 31 up to 713. Used only when enabled."
  type        = number
  default     = 7

  validation {
    condition     = var.performance_insights_retention_days == 7 || var.performance_insights_retention_days == 731 || (var.performance_insights_retention_days % 31 == 0 && var.performance_insights_retention_days >= 31 && var.performance_insights_retention_days <= 713)
    error_message = "Retention must be 7, 731, or a multiple of 31 between 31 and 713."
  }
}

variable "monitoring_interval" {
  description = "Enhanced monitoring interval in seconds. 0 turns it off (and creates no IAM role). Allowed: 0, 1, 5, 10, 15, 30, 60."
  type        = number
  default     = 0

  validation {
    condition     = contains([0, 1, 5, 10, 15, 30, 60], var.monitoring_interval)
    error_message = "monitoring_interval must be one of 0, 1, 5, 10, 15, 30, 60."
  }
}

variable "parameters" {
  description = "Extra parameter group settings keyed by parameter name (default none). Use apply_method = pending-reboot for static parameters. rds.force_ssl is fixed by the module."
  type = map(object({
    value        = string
    apply_method = optional(string, "immediate")
  }))
  default = {}

  validation {
    condition     = !contains(keys(var.parameters), "rds.force_ssl")
    error_message = "rds.force_ssl is set by the module and cannot be overridden."
  }

  validation {
    condition     = alltrue([for p in values(var.parameters) : contains(["immediate", "pending-reboot"], p.apply_method)])
    error_message = "apply_method must be immediate or pending-reboot."
  }
}

variable "backup_window" {
  description = "Daily backup window in UTC, for example 03:00-04:00. Null lets AWS choose."
  type        = string
  default     = null
}

variable "maintenance_window" {
  description = "Weekly maintenance window in UTC, for example sun:05:00-sun:06:00. Null lets AWS choose."
  type        = string
  default     = null
}

variable "enabled_cloudwatch_logs_exports" {
  description = "Log types exported to CloudWatch. Allowed for PostgreSQL: postgresql, upgrade."
  type        = list(string)
  default     = ["postgresql"]

  validation {
    condition     = alltrue([for l in var.enabled_cloudwatch_logs_exports : contains(["postgresql", "upgrade"], l)])
    error_message = "Only postgresql and upgrade are valid log exports for PostgreSQL."
  }
}

variable "auto_minor_version_upgrade" {
  description = "Apply minor engine upgrades automatically in the maintenance window."
  type        = bool
  default     = true
}

variable "copy_tags_to_snapshot" {
  description = "Copy the instance tags to its snapshots."
  type        = bool
  default     = true
}

################################################################################
# Optional read replica
################################################################################

variable "create_read_replica" {
  description = "Create one read replica of the primary (same KMS key, single-AZ, no backups). It scales reads; it is not a failover target. Needs backup_retention_days above 0."
  type        = bool
  default     = false
}

variable "replica_instance_class" {
  description = "Instance class of the replica. Null uses the primary's class."
  type        = string
  default     = null
}

variable "replica_parameters" {
  description = "Parameter overrides for a separate replica parameter group. Null (default) makes the replica reuse the primary's group. Settings such as max_connections must not be lower than the primary's."
  type = map(object({
    value        = string
    apply_method = optional(string, "immediate")
  }))
  default = null

  validation {
    condition     = var.replica_parameters == null ? true : !contains(keys(var.replica_parameters), "rds.force_ssl")
    error_message = "rds.force_ssl is set by the module and cannot be overridden."
  }
}
