# rds-postgres

A PostgreSQL instance that follows the standards: private, encrypted, no password in code, single-AZ and small by default.

## Built-in standards

- In the isolated subnets; `publicly_accessible = false` is fixed, not an input.
- Storage encrypted, gp3, SSL forced (`rds.force_ssl = 1`).
- **No password input.** `manage_master_user_password = true` makes RDS generate it and keep it in Secrets Manager; the secret ARN is an output.
- IAM database authentication on, for read-only developer access in prod (a Postgres role with `SELECT` only).
- Deletion protection on, final snapshot on, 7 days of backups.
- Generic: no database name or app name is hard-coded.

## Usage

```hcl
module "db" {
  source = "git::https://github.com/RSA-InfraStructure/Terraform-Modules.git//rds-postgres?ref=rds-postgres-v1.0.0"

  name       = "rsa-staging-db"
  vpc_id     = module.network.vpc_id
  subnet_ids = module.network.isolated_subnet_ids

  allowed_security_group_ids = [module.api.security_group_id, module.bastion.security_group_id]

  tags = { app = "api", env = "staging", owner = "devops", managed-by = "terraform" }
}
```

Developers reach it with SSM port forwarding through the `ssm-bastion` module, never directly.

### Production-style example (Multi-AZ, Performance Insights, no replica)

```hcl
module "db" {
  source = "git::https://github.com/RSA-InfraStructure/Terraform-Modules.git//rds-postgres?ref=rds-postgres-v1.2.0"

  name           = "app-prod-db"
  vpc_id         = module.network.vpc_id
  subnet_ids     = module.network.isolated_subnet_ids
  instance_class = "db.t4g.small"
  multi_az       = true

  allocated_storage     = 50
  max_allocated_storage = 200
  backup_retention_days = 14

  kms_key_id                    = module.kms.key_arn
  master_user_secret_kms_key_id = module.kms.key_arn

  performance_insights_enabled    = true # 7-day retention is free
  monitoring_interval             = 60
  backup_window                   = "03:00-04:00"
  maintenance_window              = "sun:05:00-sun:06:00"
  enabled_cloudwatch_logs_exports = ["postgresql", "upgrade"]

  allowed_security_group_ids = [module.api.security_group_id, module.bastion.security_group_id]
  tags                       = { app = "api", env = "prod", owner = "devops", managed-by = "terraform" }
}
```

### With a read replica

The replica is created from the primary with the same KMS key and security group, so clients already allowed on the primary can reach it. It is single-AZ and has no backups of its own. It scales reads only: it is not a failover target, and the application must be changed to send reads to `replica_endpoint`.

```hcl
module "db" {
  source = "git::https://github.com/RSA-InfraStructure/Terraform-Modules.git//rds-postgres?ref=rds-postgres-v1.2.0"

  # ... same inputs as the production example ...

  create_read_replica    = true
  replica_instance_class = "db.t4g.small"
}

output "read_host" {
  value = module.db.replica_endpoint
}
```

Setting `create_read_replica = false` again deletes only the replica; the primary is untouched.

## Inputs

| Name | Description | Default |
|---|---|---|
| `name`, `vpc_id`, `subnet_ids` | Identity and placement | required |
| `allowed_security_group_ids` | Who may connect | `[]` |
| `engine_version` | PostgreSQL version | `16` |
| `instance_class` | Instance size | `db.t4g.micro` |
| `allocated_storage`, `max_allocated_storage` | GiB, autoscaling limit (0 = off) | `20`, `100` |
| `multi_az` | Standby in a second AZ | `false` |
| `master_username` | Master user name | `dbadmin` |
| `backup_retention_days` | Automated backups | `7` |
| `deletion_protection` | Block deletion | `true` |
| `skip_final_snapshot` | Skip the final snapshot | `false` |
| `kms_key_id` | Custom storage key | `null` |
| `master_user_secret_kms_key_id` | Key for the generated password in Secrets Manager (use the environment's `kms` key) | `null` |
| `performance_insights_enabled` | Performance Insights, encrypted with `kms_key_id` when set | `false` |
| `performance_insights_retention_days` | 7 (free), 731, or a multiple of 31 up to 713 | `7` |
| `monitoring_interval` | Enhanced monitoring seconds (0, 1, 5, 10, 15, 30, 60). 0 = off; the IAM role `<name>-monitoring` exists only when above 0 | `0` |
| `parameters` | Extra parameter group settings, map of `{ value, apply_method }`. `rds.force_ssl` cannot be overridden | `{}` |
| `backup_window`, `maintenance_window` | UTC windows, e.g. `03:00-04:00`, `sun:05:00-sun:06:00`. Null = AWS chooses | `null` |
| `enabled_cloudwatch_logs_exports` | `postgresql` and/or `upgrade` | `["postgresql"]` |
| `auto_minor_version_upgrade` | Minor upgrades in the maintenance window | `true` |
| `copy_tags_to_snapshot` | Copy tags to snapshots | `true` |
| `create_read_replica` | One read replica of the primary (same KMS key, single-AZ, no backups). Not a failover target. Needs `backup_retention_days` above 0 | `false` |
| `replica_instance_class` | Replica class, null = same as the primary | `null` |
| `replica_parameters` | Separate replica parameter group (same shape as `parameters`). Null = reuse the primary's group. `max_connections` must not be lower than the primary's | `null` |

## Outputs

`address`, `port`, `identifier`, `arn`, `security_group_id`, `master_user_secret_arn`, `replica_endpoint` and `replica_identifier` (both `null` when there is no replica).

## Cost

`db.t4g.micro` single-AZ with 20 GiB gp3 is about $13 a month. `multi_az = true` roughly doubles the instance cost. Check the budget before enabling it.
