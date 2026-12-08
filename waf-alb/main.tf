data "aws_caller_identity" "current" {}
data "aws_region" "current" {}
data "aws_partition" "current" {}

locals {
  managed_modes = { for k, g in var.managed_rule_groups : k => coalesce(g.mode, var.mode) }
  rate_mode     = coalesce(var.rate_limit_mode, var.mode)
  log_group     = "aws-waf-logs-${var.name}"
}

################################################################################
# Web ACL
################################################################################

resource "aws_wafv2_web_acl" "this" {
  name        = var.name
  description = "Regional web ACL for ${var.name}"
  scope       = "REGIONAL"

  default_action {
    allow {}
  }

  # Rate-based rule per source IP. It acts directly, so it uses "action".
  dynamic "rule" {
    for_each = var.rate_limit == null ? [] : [1]

    content {
      name     = "rate-limit"
      priority = var.rate_limit_priority

      action {
        dynamic "count" {
          for_each = local.rate_mode == "count" ? [1] : []
          content {}
        }
        dynamic "block" {
          for_each = local.rate_mode == "block" ? [1] : []
          content {}
        }
      }

      statement {
        rate_based_statement {
          limit                 = var.rate_limit
          aggregate_key_type    = "IP"
          evaluation_window_sec = var.rate_limit_window_seconds
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = "${var.name}-rate-limit"
        sampled_requests_enabled   = true
      }
    }
  }

  # AWS managed rule groups. A rule group takes "override_action": count turns
  # all its rules into count, none keeps the group's own actions (block).
  dynamic "rule" {
    for_each = var.managed_rule_groups

    content {
      name     = rule.value.name
      priority = rule.value.priority

      override_action {
        dynamic "count" {
          for_each = local.managed_modes[rule.key] == "count" ? [1] : []
          content {}
        }
        dynamic "none" {
          for_each = local.managed_modes[rule.key] == "block" ? [1] : []
          content {}
        }
      }

      statement {
        managed_rule_group_statement {
          name        = rule.value.name
          vendor_name = rule.value.vendor_name
          version     = rule.value.version

          dynamic "rule_action_override" {
            for_each = rule.value.rule_action_overrides

            content {
              name = rule_action_override.key

              action_to_use {
                dynamic "count" {
                  for_each = rule_action_override.value == "count" ? [1] : []
                  content {}
                }
                dynamic "allow" {
                  for_each = rule_action_override.value == "allow" ? [1] : []
                  content {}
                }
                dynamic "block" {
                  for_each = rule_action_override.value == "block" ? [1] : []
                  content {}
                }
              }
            }
          }
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = "${var.name}-${rule.key}"
        sampled_requests_enabled   = true
      }
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = var.name
    sampled_requests_enabled   = true
  }

  tags = var.tags
}

resource "aws_wafv2_web_acl_association" "this" {
  resource_arn = var.alb_arn
  web_acl_arn  = aws_wafv2_web_acl.this.arn
}

################################################################################
# Logging (optional)
################################################################################

resource "aws_cloudwatch_log_group" "this" {
  count = var.enable_logging ? 1 : 0

  # WAF requires the name to start with aws-waf-logs-.
  name              = local.log_group
  retention_in_days = var.log_retention_days
  kms_key_id        = var.log_kms_key_arn

  tags = var.tags
}

data "aws_iam_policy_document" "log_delivery" {
  count = var.enable_logging && var.create_log_resource_policy ? 1 : 0

  statement {
    sid       = "AllowWafLogDelivery"
    effect    = "Allow"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.this[0].arn}:*"]

    principals {
      type        = "Service"
      identifiers = ["delivery.logs.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }

    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:${data.aws_partition.current.partition}:logs:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:*"]
    }
  }
}

resource "aws_cloudwatch_log_resource_policy" "this" {
  count = var.enable_logging && var.create_log_resource_policy ? 1 : 0

  policy_name     = "${var.name}-waf-logs"
  policy_document = data.aws_iam_policy_document.log_delivery[0].json
}

resource "aws_wafv2_web_acl_logging_configuration" "this" {
  count = var.enable_logging ? 1 : 0

  resource_arn            = aws_wafv2_web_acl.this.arn
  log_destination_configs = [aws_cloudwatch_log_group.this[0].arn]

  redacted_fields {
    single_header {
      name = "authorization"
    }
  }

  redacted_fields {
    single_header {
      name = "cookie"
    }
  }

  # Keep only matched traffic. ALLOW is by far the largest share of requests.
  logging_filter {
    default_behavior = "DROP"

    filter {
      behavior    = "KEEP"
      requirement = "MEETS_ANY"

      condition {
        action_condition {
          action = "BLOCK"
        }
      }

      condition {
        action_condition {
          action = "COUNT"
        }
      }

      condition {
        action_condition {
          action = "EXCLUDED_AS_COUNT"
        }
      }
    }
  }

  depends_on = [aws_cloudwatch_log_resource_policy.this]
}
