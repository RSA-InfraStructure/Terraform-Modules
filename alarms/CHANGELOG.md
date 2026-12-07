# Changelog

All notable changes to the alarms module. Format follows Keep a Changelog. Tags are `alarms-vX.Y.Z`.

## [1.3.0] - 2026-12-07

### Added
- Optional RDS read replica alarms: `rds_replica_instance_ids` creates a `ReplicaLag` alarm and a CPU alarm per replica. New variables `rds_replica_lag_seconds_threshold` (5), `rds_replica_lag_period_seconds` (60), `rds_replica_lag_evaluation_periods` (5) and `rds_replica_cpu_threshold` (80).
- Optional RDS freeable memory alarm: `rds_freeable_memory_mib_threshold` (null, off) applies to `rds_instance_ids`.
- Optional "service at autoscaling maximum" alarm: `ecs_max_capacity_services`. Metric is the ALB `HealthyHostCount` (no extra cost) or Container Insights `RunningTaskCount` (`source = "container_insights"`, billed).
- `CHANGELOG.md`; README documents the new inputs.

### Changed
- README example uses a placeholder email address and the current tag.

### Compatibility
- Every new input defaults to off. A consumer on `alarms-v1.2.0` that upgrades without setting them gets no plan changes. No variable or output was renamed or removed.

## [1.2.0] and earlier
- See the git history (`alarms-v1.0.0`, `alarms-v1.1.0`, `alarms-v1.2.0`). v1.1.0 added the Budgets publish option and v1.2.0 added `enable_alb_alarms`.
