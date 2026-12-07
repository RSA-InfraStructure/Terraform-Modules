# Changelog

## ecs-service-v1.3.0

- Added: `request_count_target` and `alb_arn_suffix` (ALB requests per target scaling policy, off by default), `memory_target_percent` (memory scaling policy, off by default), `scale_out_cooldown` and `scale_in_cooldown` (default `null`, not set, same as before), `ignore_desired_count` (default `false`).
- Added: resource `aws_ecs_service.pipeline_autoscaled`, used only when `ignore_desired_count = true`; it ignores `desired_count` and `task_definition`. The `service_name` output covers it.
- Backward compatible: all new inputs default to off or `null`. `aws_ecs_service.managed` and `aws_ecs_service.pipeline` keep their addresses and arguments, so existing callers see no change in their plan. Do not flip `ignore_desired_count` on an existing service (it moves the service to another resource address).

## ecs-service-v1.2.0

- Added: `force_new_deployment` (bool, default `false`), passed to both `aws_ecs_service.managed` and `aws_ecs_service.pipeline`. The AWS provider requires it to be `true` when the capacity provider strategy changes (for example `use_spot` true to false).
- Backward compatible: with the default `false` the argument equals the provider default, so existing callers see no change in their plan.

## ecs-service-v1.1.0

- Added: `image_managed_by_pipeline` (service ignores the running task definition).

## ecs-service-v1.0.0

- Initial release.
