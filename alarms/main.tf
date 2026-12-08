data "aws_caller_identity" "current" {}

################################################################################
# Notification topic
################################################################################

# A customer managed key is needed because CloudWatch cannot publish to a topic
# encrypted with the AWS managed SNS key.
data "aws_iam_policy_document" "topic_key" {
  statement {
    sid       = "EnableIamPolicies"
    actions   = ["kms:*"]
    resources = ["*"]

    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"]
    }
  }

  statement {
    sid       = "AllowCloudWatchToPublish"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey*"]
    resources = ["*"]

    principals {
      type        = "Service"
      identifiers = ["cloudwatch.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }

  # AWS Budgets (budget alerts) must be able to use the key to publish to an encrypted topic.
  dynamic "statement" {
    for_each = var.allow_budgets_publish ? [1] : []

    content {
      sid       = "AllowBudgetsToPublish"
      actions   = ["kms:Decrypt", "kms:GenerateDataKey*"]
      resources = ["*"]

      principals {
        type        = "Service"
        identifiers = ["budgets.amazonaws.com"]
      }

      condition {
        test     = "StringEquals"
        variable = "aws:SourceAccount"
        values   = [data.aws_caller_identity.current.account_id]
      }
    }
  }
}

resource "aws_kms_key" "topic" {
  description         = "Encrypts the ${var.name} alarm topic"
  enable_key_rotation = true
  policy              = data.aws_iam_policy_document.topic_key.json

  tags = merge(var.tags, { Name = "${var.name}-alarms" })
}

resource "aws_kms_alias" "topic" {
  name          = "alias/${var.name}-alarms"
  target_key_id = aws_kms_key.topic.key_id
}

resource "aws_sns_topic" "this" {
  name              = "${var.name}-alarms"
  kms_master_key_id = aws_kms_key.topic.arn

  tags = merge(var.tags, { Name = "${var.name}-alarms" })
}

# Setting a topic policy replaces the default one, so the default statement is repeated here.
# It keeps CloudWatch alarms and the account's own principals working as before.
data "aws_iam_policy_document" "topic" {
  count = var.allow_budgets_publish ? 1 : 0

  statement {
    sid = "DefaultAccountAccess"
    actions = [
      "SNS:GetTopicAttributes",
      "SNS:SetTopicAttributes",
      "SNS:AddPermission",
      "SNS:RemovePermission",
      "SNS:DeleteTopic",
      "SNS:Subscribe",
      "SNS:ListSubscriptionsByTopic",
      "SNS:Publish",
    ]
    resources = [aws_sns_topic.this.arn]

    principals {
      type        = "AWS"
      identifiers = ["*"]
    }

    condition {
      test     = "StringEquals"
      variable = "AWS:SourceOwner"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }

  statement {
    sid       = "AllowBudgetsToPublish"
    actions   = ["SNS:Publish"]
    resources = [aws_sns_topic.this.arn]

    principals {
      type        = "Service"
      identifiers = ["budgets.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }

    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:aws:budgets::${data.aws_caller_identity.current.account_id}:*"]
    }
  }
}

resource "aws_sns_topic_policy" "this" {
  count = var.allow_budgets_publish ? 1 : 0

  arn    = aws_sns_topic.this.arn
  policy = data.aws_iam_policy_document.topic[0].json
}

resource "aws_sns_topic_subscription" "email" {
  for_each = toset(var.emails)

  topic_arn = aws_sns_topic.this.arn
  protocol  = "email"
  endpoint  = each.value
}

################################################################################
# Load balancer
################################################################################

locals {
  # Whether to create the load balancer alarms. When enable_alb_alarms is set (true or false) the
  # answer does not depend on alb_arn_suffix, so it is known at plan time even when the load
  # balancer is created in the same apply. When it is null the old behaviour applies.
  alb_alarms = var.enable_alb_alarms == null ? var.alb_arn_suffix != null : var.enable_alb_alarms
}

resource "aws_cloudwatch_metric_alarm" "alb_5xx" {
  count = local.alb_alarms ? 1 : 0

  alarm_name          = "${var.name}-alb-5xx"
  alarm_description   = "The load balancer itself returned 5xx errors"
  namespace           = "AWS/ApplicationELB"
  metric_name         = "HTTPCode_ELB_5XX_Count"
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = var.alb_5xx_threshold
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.this.arn]

  dimensions = {
    LoadBalancer = var.alb_arn_suffix
  }

  tags = var.tags
}

resource "aws_cloudwatch_metric_alarm" "unhealthy_hosts" {
  for_each = local.alb_alarms ? var.target_group_arn_suffixes : {}

  alarm_name          = "${var.name}-${each.key}-unhealthy"
  alarm_description   = "${each.key} has unhealthy targets"
  namespace           = "AWS/ApplicationELB"
  metric_name         = "UnHealthyHostCount"
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 3
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.this.arn]

  dimensions = {
    LoadBalancer = var.alb_arn_suffix
    TargetGroup  = each.value
  }

  tags = var.tags
}

################################################################################
# ECS services
################################################################################

resource "aws_cloudwatch_metric_alarm" "ecs_cpu" {
  for_each = var.ecs_services

  alarm_name          = "${var.name}-${each.key}-cpu"
  alarm_description   = "${each.key} CPU is high"
  namespace           = "AWS/ECS"
  metric_name         = "CPUUtilization"
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 2
  threshold           = var.ecs_cpu_threshold
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.this.arn]

  dimensions = {
    ClusterName = each.value.cluster_name
    ServiceName = each.value.service_name
  }

  tags = var.tags
}

resource "aws_cloudwatch_metric_alarm" "ecs_memory" {
  for_each = var.ecs_services

  alarm_name          = "${var.name}-${each.key}-memory"
  alarm_description   = "${each.key} memory is high"
  namespace           = "AWS/ECS"
  metric_name         = "MemoryUtilization"
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 2
  threshold           = var.ecs_memory_threshold
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.this.arn]

  dimensions = {
    ClusterName = each.value.cluster_name
    ServiceName = each.value.service_name
  }

  tags = var.tags
}

################################################################################
# RDS
################################################################################

resource "aws_cloudwatch_metric_alarm" "rds_cpu" {
  for_each = toset(var.rds_instance_ids)

  alarm_name          = "${var.name}-${each.value}-cpu"
  alarm_description   = "${each.value} CPU is high"
  namespace           = "AWS/RDS"
  metric_name         = "CPUUtilization"
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 2
  threshold           = var.rds_cpu_threshold
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.this.arn]

  dimensions = {
    DBInstanceIdentifier = each.value
  }

  tags = var.tags
}

resource "aws_cloudwatch_metric_alarm" "rds_free_storage" {
  for_each = toset(var.rds_instance_ids)

  alarm_name          = "${var.name}-${each.value}-free-storage"
  alarm_description   = "${each.value} is running out of storage"
  namespace           = "AWS/RDS"
  metric_name         = "FreeStorageSpace"
  statistic           = "Minimum"
  period              = 300
  evaluation_periods  = 1
  threshold           = var.rds_free_storage_gib_threshold * 1073741824
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "breaching"
  alarm_actions       = [aws_sns_topic.this.arn]

  dimensions = {
    DBInstanceIdentifier = each.value
  }

  tags = var.tags
}

resource "aws_cloudwatch_metric_alarm" "rds_connections" {
  for_each = toset(var.rds_instance_ids)

  alarm_name          = "${var.name}-${each.value}-connections"
  alarm_description   = "${each.value} has many connections"
  namespace           = "AWS/RDS"
  metric_name         = "DatabaseConnections"
  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 2
  threshold           = var.rds_connections_threshold
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.this.arn]

  dimensions = {
    DBInstanceIdentifier = each.value
  }

  tags = var.tags
}

resource "aws_cloudwatch_metric_alarm" "rds_freeable_memory" {
  for_each = var.rds_freeable_memory_mib_threshold == null ? toset([]) : toset(var.rds_instance_ids)

  alarm_name          = "${var.name}-${each.value}-freeable-memory"
  alarm_description   = "${each.value} is running low on memory"
  namespace           = "AWS/RDS"
  metric_name         = "FreeableMemory"
  statistic           = "Minimum"
  period              = 300
  evaluation_periods  = 3
  threshold           = var.rds_freeable_memory_mib_threshold * 1048576
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.this.arn]

  dimensions = {
    DBInstanceIdentifier = each.value
  }

  tags = var.tags
}

################################################################################
# RDS read replicas (off unless rds_replica_instance_ids is set)
################################################################################

resource "aws_cloudwatch_metric_alarm" "rds_replica_lag" {
  for_each = toset(var.rds_replica_instance_ids)

  alarm_name          = "${var.name}-${each.value}-replica-lag"
  alarm_description   = "${each.value} is lagging behind its primary"
  namespace           = "AWS/RDS"
  metric_name         = "ReplicaLag"
  statistic           = "Maximum"
  period              = var.rds_replica_lag_period_seconds
  evaluation_periods  = var.rds_replica_lag_evaluation_periods
  threshold           = var.rds_replica_lag_seconds_threshold
  comparison_operator = "GreaterThanOrEqualToThreshold"
  # No data means replication stopped or the replica is gone, so it is treated as a breach.
  treat_missing_data = "breaching"
  alarm_actions      = [aws_sns_topic.this.arn]

  dimensions = {
    DBInstanceIdentifier = each.value
  }

  tags = var.tags
}

resource "aws_cloudwatch_metric_alarm" "rds_replica_cpu" {
  for_each = toset(var.rds_replica_instance_ids)

  alarm_name          = "${var.name}-${each.value}-replica-cpu"
  alarm_description   = "${each.value} CPU is high"
  namespace           = "AWS/RDS"
  metric_name         = "CPUUtilization"
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 2
  threshold           = var.rds_replica_cpu_threshold
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.this.arn]

  dimensions = {
    DBInstanceIdentifier = each.value
  }

  tags = var.tags
}

################################################################################
# ECS services at their autoscaling maximum (off unless ecs_max_capacity_services is set)
################################################################################

resource "aws_cloudwatch_metric_alarm" "ecs_at_max_capacity" {
  for_each = var.ecs_max_capacity_services

  alarm_name          = "${var.name}-${each.key}-at-max-capacity"
  alarm_description   = "${each.key} has been at its autoscaling maximum (${each.value.max_capacity} tasks) for ${each.value.period_minutes} minutes. Raising the maximum is a cost decision."
  namespace           = each.value.source == "container_insights" ? "ECS/ContainerInsights" : "AWS/ApplicationELB"
  metric_name         = each.value.source == "container_insights" ? "RunningTaskCount" : "HealthyHostCount"
  statistic           = "Minimum"
  period              = 60
  evaluation_periods  = each.value.period_minutes
  threshold           = each.value.max_capacity
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.this.arn]

  dimensions = each.value.source == "container_insights" ? {
    ClusterName = each.value.cluster_name
    ServiceName = each.value.service_name
    } : {
    LoadBalancer = var.alb_arn_suffix
    TargetGroup  = each.value.target_group_arn_suffix
  }

  tags = var.tags

  lifecycle {
    precondition {
      condition     = each.value.source == "container_insights" || var.alb_arn_suffix != null
      error_message = "The healthy_hosts source needs alb_arn_suffix to be set."
    }
  }
}
