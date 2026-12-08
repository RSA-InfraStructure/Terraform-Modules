# ecs-service

One application service on ECS Fargate, behind the shared ALB. It enforces the container standards so every app gets them by default.

## Built-in standards

- **CPU and memory are always set** (required inputs; no unlimited option).
- **Health checks**: a container health check plus the target group health check on `health_check_path` (default `/health`), with a grace period.
- **No `latest` tag**: the `image` input is rejected if it uses `latest` or has no tag or digest. Use the git SHA.
- **Safe deploys**: deployment circuit breaker with automatic rollback, minimum healthy 100%, maximum 200%.
- **Secrets by reference**: `secrets` maps environment variable names to Secrets Manager ARNs; the values never appear in the task definition or in Terraform.
- **Cheap defaults**: ARM64, one task, 14-day logs, optional Fargate Spot for staging.
- The service accepts traffic only from the ALB security group.

## Usage

```hcl
module "api" {
  source = "git::https://github.com/RSA-InfraStructure/Terraform-Modules.git//ecs-service?ref=ecs-service-v1.0.0"

  name        = "rsa-staging-api"
  cluster_arn = module.cluster.cluster_arn
  vpc_id      = module.network.vpc_id
  subnet_ids  = module.network.private_subnet_ids

  image          = "${module.ecr.repository_urls["api"]}:${var.image_tag}"
  container_port = 8080
  cpu            = 256
  memory         = 512

  listener_arn           = module.alb.https_listener_arn
  alb_security_group_id  = module.alb.security_group_id
  host_headers           = ["api.staging.example.com"]
  listener_rule_priority = 100

  environment = { LOG_LEVEL = "info" }
  secrets     = { DATABASE_URL = module.secrets.secret_arns["api-database-url"] }

  use_spot = true # staging only

  tags = { app = "api", env = "staging", owner = "devops", managed-by = "terraform" }
}
```

## Deploying new versions from the app pipeline

Set `image_managed_by_pipeline = true`. Terraform then creates the service with `image` as the **first** (bootstrap) image and ignores which task definition the service runs afterwards, so an infra apply never reverts a deployment. There is no PR per deployment: the app pipeline does it.

What the pipeline does for each deploy (with a narrow, per-environment OIDC role):

1. `aws ecs describe-task-definition` for the **family** (`<name>`) to get its **latest** revision. Use the latest revision, not the one the service runs, so config changes Terraform made since the last deploy (variables, secrets, limits) are kept.
2. Replace only the container `image` with `<repo>:<git SHA>`, and register the result as a new revision.
3. `aws ecs update-service` to that revision, then `aws ecs wait services-stable`. The circuit breaker rolls back by itself if the new tasks fail their health checks.
4. Roll back by pointing the service at the previous revision.

The deploy role needs only `ecs:DescribeTaskDefinition`, `ecs:RegisterTaskDefinition`, `ecs:UpdateService`, `ecs:DescribeServices` and `iam:PassRole` for the `execution_role_arn` and `task_role_arn` outputs.

Infra changes (cpu, memory, variables, secrets, networking) still go through Terraform. An apply registers a new revision with the bootstrap image; the next deploy replaces that image with the new SHA, so nothing is lost.

## Autoscaling

Set `enable_autoscaling = true` with `min_capacity` and `max_capacity` (`max_capacity` is the cost ceiling). Target-tracking policies, all optional except CPU:

| Policy | Turned on by | Notes |
|---|---|---|
| CPU (`<name>-cpu`) | `enable_autoscaling` | Target `cpu_target_percent`, default 70 |
| ALB requests per target (`<name>-requests`) | `request_count_target` (requests per target per minute) | Also set `alb_arn_suffix` (`alb_arn_suffix` output of the `alb` module); the module builds the `ALBRequestCountPerTarget` resource label from it and the target group |
| Memory (`<name>-memory`) | `memory_target_percent` | |

`scale_out_cooldown` and `scale_in_cooldown` (seconds) apply to every policy. The default `null` does not set them, so AWS applies its own default, exactly as in earlier versions. With several policies, the service scales out when any one needs it and scales in only when all agree.

### Terraform and the autoscaler (`desired_count`)

By default Terraform keeps `desired_count` in the plan, so an apply can reset a scaled-out service. Set `ignore_desired_count = true` (needs `image_managed_by_pipeline = true` and `enable_autoscaling = true`) and Terraform ignores `desired_count` as well as `task_definition`. `ignore_changes` cannot be conditional, so this variant is a separate resource, `aws_ecs_service.pipeline_autoscaled`. Existing callers keep `aws_ecs_service.managed` or `aws_ecs_service.pipeline`; their addresses do not move.

Set `ignore_desired_count` when the service is created. Changing it on an existing service moves it to another resource address (destroy and recreate, or a manual state move), so do not flip it on a live service. `desired_count` is then only the initial count; use `min_capacity` and `max_capacity` to change scale limits (an apply changes only the scalable target, not the running count).

```hcl
module "backend" {
  source = "git::https://github.com/RSA-InfraStructure/Terraform-Modules.git//ecs-service?ref=ecs-service-v1.3.0"
  # ... required inputs ...
  image_managed_by_pipeline = true
  enable_autoscaling        = true
  ignore_desired_count      = true
  desired_count             = 2
  min_capacity              = 2
  max_capacity              = 4
  cpu_target_percent        = 60
  request_count_target      = 3000
  alb_arn_suffix            = module.alb.alb_arn_suffix
  scale_out_cooldown        = 60
  scale_in_cooldown         = 300
}
```

## Notes

- The default container health check runs `curl` inside the image. If your image has no `curl`, set `container_health_check_command`.
- Fargate allows only certain cpu and memory pairs (for example 256 CPU with 512, 1024 or 2048 MiB). AWS rejects an invalid pair at apply time.
- With `enable_autoscaling = true` and the default `ignore_desired_count = false`, Terraform and autoscaling both manage the task count: set `desired_count` equal to `min_capacity`, and expect an apply to reset a scaled-out service to that count. To avoid this, use `ignore_desired_count` (see Autoscaling).
- Changing `use_spot` changes the service capacity provider strategy. The AWS provider then requires `force_new_deployment = true` in that plan (it fails with "force_new_deployment should be true when capacity_provider_strategy is being updated" otherwise). Set it in the same PR as the `use_spot` change. The apply runs one ordinary rolling deployment of the revision the service already runs; with `image_managed_by_pipeline = true` the image is not reverted.
- A DNS record for `host_headers` must point at the ALB (see the `alb` and `dns-certs` modules).

## Inputs (main ones)

| Name | Description | Default |
|---|---|---|
| `name`, `cluster_arn`, `vpc_id`, `subnet_ids` | Where it runs | required |
| `image` | Image with an immutable tag | required |
| `container_port`, `cpu`, `memory` | App port and limits | required |
| `listener_arn`, `alb_security_group_id`, `host_headers`, `listener_rule_priority` | ALB wiring | required |
| `architecture` | `ARM64` or `X86_64` | `ARM64` |
| `desired_count` | Tasks | `1` |
| `use_spot` | Fargate Spot | `false` |
| `force_new_deployment` | Force a new deployment on apply; required when the capacity provider strategy changes | `false` |
| `health_check_path` | Health endpoint | `/health` |
| `environment`, `secrets` | Variables, and secret ARNs | `{}` |
| `task_role_policy_json` | What the app may do in AWS | `null` |
| `enable_autoscaling`, `min_capacity`, `max_capacity`, `cpu_target_percent` | Scaling | off, 1, 2, 70 |
| `request_count_target`, `alb_arn_suffix` | ALB requests per target scaling (`alb_arn_suffix` required with it) | `null` (off), `null` |
| `memory_target_percent` | Memory target scaling | `null` (off) |
| `scale_out_cooldown`, `scale_in_cooldown` | Cooldown seconds for all policies; `null` keeps the AWS default | `null`, `null` |
| `ignore_desired_count` | Terraform ignores `desired_count` (needs `image_managed_by_pipeline` and `enable_autoscaling`); uses `aws_ecs_service.pipeline_autoscaled` | `false` |
| `log_retention_days` | Log retention | `14` |

## Outputs

`service_name`, `task_definition_arn`, `security_group_id`, `target_group_arn_suffix`, `log_group_name`, `task_role_arn`, `execution_role_arn`.

## Cost

A 0.25 vCPU / 0.5 GB ARM64 task costs about $9 a month running all day (about $3 on Spot). Plus logs and the shared ALB.
