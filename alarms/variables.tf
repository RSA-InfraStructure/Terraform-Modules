variable "name" {
  description = "Name prefix, e.g. rsa-staging."
  type        = string
}

variable "emails" {
  description = "Email addresses subscribed to the alarm topic. Each person must confirm the subscription email."
  type        = list(string)
  default     = []
}

variable "allow_budgets_publish" {
  description = "Let AWS Budgets publish to the topic (topic policy and KMS key policy statements), so budget alerts such as the service-budget module can reach it. Setting it replaces the topic's default policy with an equivalent one plus the Budgets statement."
  type        = bool
  default     = false
}

variable "alb_arn_suffix" {
  description = "ARN suffix of the ALB (alb module output). Null skips the load balancer alarms."
  type        = string
  default     = null
}

variable "enable_alb_alarms" {
  description = "Create the load balancer alarms. Set true or false explicitly when alb_arn_suffix comes from a load balancer created in the same apply, so the plan can count the alarms before the load balancer exists. Null (default) means: create them when alb_arn_suffix is set."
  type        = bool
  default     = null
}

variable "target_group_arn_suffixes" {
  description = "Map of service name to target group ARN suffix (ecs-service output), for the unhealthy host alarms. Needs alb_arn_suffix."
  type        = map(string)
  default     = {}
}

variable "ecs_services" {
  description = "ECS services to watch for high CPU and memory, keyed by a short name."
  type = map(object({
    cluster_name = string
    service_name = string
  }))
  default = {}
}

variable "rds_instance_ids" {
  description = "RDS instance identifiers to watch for CPU, free storage and connections."
  type        = list(string)
  default     = []
}

variable "alb_5xx_threshold" {
  description = "ALB-generated 5xx responses in 5 minutes that trigger the alarm."
  type        = number
  default     = 10
}

variable "ecs_cpu_threshold" {
  description = "ECS service CPU percent that triggers the alarm."
  type        = number
  default     = 85
}

variable "ecs_memory_threshold" {
  description = "ECS service memory percent that triggers the alarm."
  type        = number
  default     = 85
}

variable "rds_cpu_threshold" {
  description = "RDS CPU percent that triggers the alarm."
  type        = number
  default     = 80
}

variable "rds_free_storage_gib_threshold" {
  description = "RDS free storage in GiB below which the alarm triggers."
  type        = number
  default     = 5
}

variable "rds_connections_threshold" {
  description = "RDS connection count that triggers the alarm."
  type        = number
  default     = 80
}

variable "rds_freeable_memory_mib_threshold" {
  description = "RDS freeable memory in MiB below which the alarm triggers, for every instance in rds_instance_ids. Null (default) creates no freeable memory alarms."
  type        = number
  default     = null

  validation {
    condition     = var.rds_freeable_memory_mib_threshold == null ? true : var.rds_freeable_memory_mib_threshold > 0
    error_message = "rds_freeable_memory_mib_threshold must be null or greater than 0."
  }
}

variable "rds_replica_instance_ids" {
  description = "RDS read replica identifiers to watch for replica lag and CPU. Empty (default) creates no replica alarms."
  type        = list(string)
  default     = []
}

variable "rds_replica_lag_seconds_threshold" {
  description = "Replica lag in seconds at or above which the alarm triggers."
  type        = number
  default     = 5

  validation {
    condition     = var.rds_replica_lag_seconds_threshold > 0
    error_message = "rds_replica_lag_seconds_threshold must be greater than 0."
  }
}

variable "rds_replica_lag_period_seconds" {
  description = "Length of one replica lag evaluation period in seconds (RDS publishes every 60 seconds)."
  type        = number
  default     = 60

  validation {
    condition     = var.rds_replica_lag_period_seconds >= 60 && var.rds_replica_lag_period_seconds % 60 == 0
    error_message = "rds_replica_lag_period_seconds must be a multiple of 60."
  }
}

variable "rds_replica_lag_evaluation_periods" {
  description = "Consecutive periods at or above the threshold before the replica lag alarm triggers. With the defaults, 5 x 60 s means lag stayed at or above the threshold for 5 minutes."
  type        = number
  default     = 5

  validation {
    condition     = var.rds_replica_lag_evaluation_periods >= 1 && floor(var.rds_replica_lag_evaluation_periods) == var.rds_replica_lag_evaluation_periods
    error_message = "rds_replica_lag_evaluation_periods must be a whole number of at least 1."
  }
}

variable "rds_replica_cpu_threshold" {
  description = "Read replica CPU percent that triggers the alarm."
  type        = number
  default     = 80

  validation {
    condition     = var.rds_replica_cpu_threshold > 0 && var.rds_replica_cpu_threshold <= 100
    error_message = "rds_replica_cpu_threshold must be between 1 and 100."
  }
}

variable "ecs_max_capacity_services" {
  description = <<-EOT
    ECS services to alarm on when they sit at their autoscaling maximum, keyed by a short name. Default empty (no alarms).
    - max_capacity: the autoscaling maximum (the same value given to the ecs-service module).
    - source "healthy_hosts" (default): free. Uses the ALB HealthyHostCount of the service's target group (needs alb_arn_suffix and target_group_arn_suffix). No Container Insights needed.
    - source "container_insights": uses ECS/ContainerInsights RunningTaskCount. Needs Container Insights enabled on the cluster, which is billed (see README).
    The alarm triggers when the count stays at or above max_capacity for the whole period (period_minutes, default 15). A rolling deploy at the maximum can also trigger it.
  EOT
  type = map(object({
    max_capacity            = number
    source                  = optional(string, "healthy_hosts")
    cluster_name            = optional(string)
    service_name            = optional(string)
    target_group_arn_suffix = optional(string)
    period_minutes          = optional(number, 15)
  }))
  default = {}

  validation {
    condition     = alltrue([for s in values(var.ecs_max_capacity_services) : s.max_capacity >= 1 && floor(s.max_capacity) == s.max_capacity])
    error_message = "max_capacity must be a whole number of at least 1."
  }

  validation {
    condition     = alltrue([for s in values(var.ecs_max_capacity_services) : contains(["healthy_hosts", "container_insights"], s.source)])
    error_message = "source must be healthy_hosts or container_insights."
  }

  validation {
    condition = alltrue([
      for s in values(var.ecs_max_capacity_services) :
      s.source == "healthy_hosts" ? s.target_group_arn_suffix != null : (s.cluster_name != null && s.service_name != null)
    ])
    error_message = "healthy_hosts needs target_group_arn_suffix; container_insights needs cluster_name and service_name."
  }

  validation {
    condition     = alltrue([for s in values(var.ecs_max_capacity_services) : s.period_minutes >= 1 && floor(s.period_minutes) == s.period_minutes])
    error_message = "period_minutes must be a whole number of at least 1."
  }
}

variable "tags" {
  description = "Tags applied to all resources."
  type        = map(string)
  default     = {}
}
