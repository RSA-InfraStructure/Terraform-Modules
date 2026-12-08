# Changelog

## rds-postgres-v1.2.0

- Added, all optional and off by default: `performance_insights_enabled` and `performance_insights_retention_days` (uses `kms_key_id`), `monitoring_interval` (0 = off; the `<name>-monitoring` IAM role and policy attachment are created only when above 0), `parameters` (map merged into the parameter group), `backup_window`, `maintenance_window`, `enabled_cloudwatch_logs_exports` (adds `upgrade`), `auto_minor_version_upgrade`, `copy_tags_to_snapshot`.
- Added: optional read replica (`create_read_replica`, `replica_instance_class`, `replica_parameters`) with outputs `replica_endpoint` and `replica_identifier` (null when off). Same KMS key and security group, single-AZ, no backups, not a failover target.
- Backward compatible: every default equals the v1.1.0 behaviour, so v1.1.0 callers see no change in their plan. Only new, count-guarded resources and two new null outputs are added.

## rds-postgres-v1.1.0

- Master password secret encrypted with a chosen KMS key (`master_user_secret_kms_key_id`).

## rds-postgres-v1.0.0

- Initial release.
