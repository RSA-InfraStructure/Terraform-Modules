variable "name" {
  description = "Name of the web ACL, e.g. app-prod. Also used for the log group (aws-waf-logs-<name>) and metric names. Letters, digits, hyphens and underscores only."
  type        = string

  validation {
    condition     = can(regex("^[a-zA-Z0-9_-]{1,100}$", var.name))
    error_message = "name must be 1 to 100 characters: letters, digits, hyphens and underscores."
  }
}

variable "alb_arn" {
  description = "ARN of the Application Load Balancer to protect. A regional web ACL can only be associated with an ALB (or another regional resource), never with CloudFront."
  type        = string

  validation {
    condition     = can(regex("^arn:aws[a-z-]*:elasticloadbalancing:[a-z0-9-]+:[0-9]{12}:loadbalancer/app/", var.alb_arn))
    error_message = "alb_arn must be the ARN of an Application Load Balancer (loadbalancer/app/...)."
  }
}

variable "mode" {
  description = "Default enforcement mode of every rule: \"count\" only counts and logs matches, \"block\" blocks them. Starts in count so false positives can be reviewed before blocking. Flip to block after reviewing sampled requests and the WAF log."
  type        = string
  default     = "count"

  validation {
    condition     = contains(["count", "block"], var.mode)
    error_message = "mode must be \"count\" or \"block\"."
  }
}

variable "managed_rule_groups" {
  description = <<-EOT
    AWS managed rule groups, keyed by a short label. Each needs a unique priority.
    - name: rule group name
    - vendor_name: default "AWS"
    - priority: evaluation order (lower first), unique across all rules of the ACL
    - version: pin a version, null = default version
    - mode: "count" or "block"; null = use var.mode
    - rule_action_overrides: map of rule name to "count", "allow" or "block", to tune one noisy rule inside the group (for example SizeRestrictions_BODY = "count")
    Default: Common and KnownBadInputs. Add the SQL database group (AWSManagedRulesSQLiRuleSet) as a third entry if wanted (about $1 a month more per rule group).
  EOT
  type = map(object({
    name                  = string
    vendor_name           = optional(string, "AWS")
    priority              = number
    version               = optional(string)
    mode                  = optional(string)
    rule_action_overrides = optional(map(string), {})
  }))
  default = {
    common = {
      name     = "AWSManagedRulesCommonRuleSet"
      priority = 10
    }
    known_bad_inputs = {
      name     = "AWSManagedRulesKnownBadInputsRuleSet"
      priority = 20
    }
  }

  validation {
    condition     = alltrue([for k, g in var.managed_rule_groups : can(regex("^[a-zA-Z0-9_-]{1,40}$", k))])
    error_message = "managed_rule_groups keys must be 1 to 40 characters: letters, digits, hyphens and underscores."
  }

  validation {
    condition     = alltrue([for g in values(var.managed_rule_groups) : g.mode == null || contains(["count", "block"], coalesce(g.mode, "count"))])
    error_message = "managed_rule_groups[*].mode must be null, \"count\" or \"block\"."
  }

  validation {
    condition     = alltrue([for g in values(var.managed_rule_groups) : alltrue([for a in values(g.rule_action_overrides) : contains(["count", "allow", "block"], a)])])
    error_message = "managed_rule_groups[*].rule_action_overrides values must be \"count\", \"allow\" or \"block\"."
  }

  validation {
    condition     = length(distinct([for g in values(var.managed_rule_groups) : g.priority])) == length(var.managed_rule_groups)
    error_message = "managed_rule_groups priorities must be unique."
  }

  validation {
    condition     = alltrue([for g in values(var.managed_rule_groups) : g.priority >= 0])
    error_message = "managed_rule_groups priorities must be zero or higher."
  }
}

variable "rate_limit" {
  description = "Maximum requests per source IP inside rate_limit_window_seconds before the rate rule matches. null turns the rate rule off (default 2000 per 5 minutes). Mobile carriers share IPs (CGNAT): set it with a traffic baseline and keep count mode until then."
  type        = number
  default     = 2000

  validation {
    condition     = var.rate_limit == null || (coalesce(var.rate_limit, 10) >= 10 && coalesce(var.rate_limit, 10) <= 2000000000)
    error_message = "rate_limit must be null or between 10 and 2000000000."
  }
}

variable "rate_limit_window_seconds" {
  description = "Evaluation window of the rate rule in seconds."
  type        = number
  default     = 300

  validation {
    condition     = contains([60, 120, 300, 600], var.rate_limit_window_seconds)
    error_message = "rate_limit_window_seconds must be 60, 120, 300 or 600."
  }
}

variable "rate_limit_mode" {
  description = "Mode of the rate rule: \"count\" or \"block\". null = use var.mode."
  type        = string
  default     = null

  validation {
    condition     = var.rate_limit_mode == null || contains(["count", "block"], coalesce(var.rate_limit_mode, "count"))
    error_message = "rate_limit_mode must be null, \"count\" or \"block\"."
  }
}

variable "rate_limit_priority" {
  description = "Priority of the rate rule. Must differ from every managed rule group priority. Default 1 evaluates it first."
  type        = number
  default     = 1

  validation {
    condition     = var.rate_limit_priority >= 0
    error_message = "rate_limit_priority must be zero or higher."
  }

  validation {
    condition     = !contains([for g in values(var.managed_rule_groups) : g.priority], var.rate_limit_priority)
    error_message = "rate_limit_priority must not equal a managed_rule_groups priority."
  }
}

variable "enable_logging" {
  description = "Send WAF logs to a CloudWatch log group named aws-waf-logs-<name>. Only BLOCK and COUNT matches are kept (ALLOW is dropped) and the authorization and cookie headers are redacted, which keeps ingest cost low."
  type        = bool
  default     = true
}

variable "log_retention_days" {
  description = "Retention of the WAF log group in days."
  type        = number
  default     = 14

  validation {
    condition     = contains([1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653], var.log_retention_days)
    error_message = "log_retention_days must be a retention value supported by CloudWatch Logs."
  }
}

variable "log_kms_key_arn" {
  description = "Optional customer managed KMS key for the log group. The key policy must allow the CloudWatch Logs service. null uses the default CloudWatch encryption."
  type        = string
  default     = null
}

variable "create_log_resource_policy" {
  description = "Create the CloudWatch Logs resource policy that lets WAF deliver to the log group. CloudWatch Logs allows 10 resource policies per account and region: set false if you already have a shared policy that covers aws-waf-logs-* groups."
  type        = bool
  default     = true
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
