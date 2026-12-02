# Changelog

## ecs-service-v1.2.0

- Added: `force_new_deployment` (bool, default `false`), passed to both `aws_ecs_service.managed` and `aws_ecs_service.pipeline`. The AWS provider requires it to be `true` when the capacity provider strategy changes (for example `use_spot` true to false).
- Backward compatible: with the default `false` the argument equals the provider default, so existing callers see no change in their plan.

## ecs-service-v1.1.0

- Added: `image_managed_by_pipeline` (service ignores the running task definition).

## ecs-service-v1.0.0

- Initial release.
