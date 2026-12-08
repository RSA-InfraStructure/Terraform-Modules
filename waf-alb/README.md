# waf-alb

A regional AWS WAFv2 web ACL attached to an Application Load Balancer, with AWS managed rule groups, a per-IP rate rule and optional filtered logging to CloudWatch. Generic: no application names. Create one per ALB (one shared ALB per environment, so one per environment).

## What it creates

- `aws_wafv2_web_acl` (scope `REGIONAL`, default action allow) with:
  - AWS managed rule groups from `managed_rule_groups` (default: `AWSManagedRulesCommonRuleSet` priority 10, `AWSManagedRulesKnownBadInputsRuleSet` priority 20).
  - A rate-based rule `rate-limit` per source IP (default 2000 requests per 300 seconds, priority 1). Set `rate_limit = null` to omit it.
- `aws_wafv2_web_acl_association` to the ALB.
- When `enable_logging = true` (default): CloudWatch log group `aws-waf-logs-<name>`, a log resource policy (`create_log_resource_policy`) and the logging configuration. The filter KEEPS only BLOCK, COUNT and EXCLUDED_AS_COUNT matches and drops ALLOW; the `authorization` and `cookie` headers are redacted.

Not included on purpose: Bot Control, Account Takeover Prevention (expensive), IP reputation list, SQL database rule group (add it through `managed_rule_groups` if needed).

## Count first, block later

`mode` defaults to `count`: every rule only counts and logs matches, nothing is blocked. Review sampled requests and the log group, tune noisy rules with `rule_action_overrides` (the common set's `SizeRestrictions_BODY` often false-positives on JSON APIs and uploads), then set `mode = "block"`. Individual rule groups can override with their own `mode`; the rate rule with `rate_limit_mode`. Mobile carriers share IPs (CGNAT), so check the rate limit against a traffic baseline before blocking. Keep a load generator on one IP in mind during load tests.

## Usage

```hcl
module "waf" {
  source = "git::https://github.com/RSA-InfraStructure/Terraform-Modules.git//waf-alb?ref=waf-alb-v1.0.0"

  name    = "app-prod"
  alb_arn = module.alb.alb_arn

  mode       = "count" # flip to "block" after reviewing the counted requests
  rate_limit = 2000

  tags = { app = "platform", env = "prod", owner = "devops", managed-by = "terraform" }
}
```

A full example is in `examples/basic` (used for `terraform validate`, not applied).

Add a managed group:

```hcl
managed_rule_groups = {
  common           = { name = "AWSManagedRulesCommonRuleSet", priority = 10, rule_action_overrides = { SizeRestrictions_BODY = "count" } }
  known_bad_inputs = { name = "AWSManagedRulesKnownBadInputsRuleSet", priority = 20 }
  sqli             = { name = "AWSManagedRulesSQLiRuleSet", priority = 30 }
}
```

If the ALB is created in the same apply as the web ACL, no extra `depends_on` is needed: the ARN reference orders them. If the ALB is gated with `count`, gate this module the same way.

## Inputs

| Name | Description | Default |
|---|---|---|
| `name` | Web ACL name; also log group suffix and metric prefix | required |
| `alb_arn` | ARN of the ALB to protect | required |
| `mode` | `count` or `block`, default for every rule | `count` |
| `managed_rule_groups` | Map of managed groups: `name`, `vendor_name` (`AWS`), `priority`, `version`, `mode`, `rule_action_overrides` | Common (10), KnownBadInputs (20) |
| `rate_limit` | Requests per IP per window; `null` = no rate rule | `2000` |
| `rate_limit_window_seconds` | 60, 120, 300 or 600 | `300` |
| `rate_limit_mode` | `count`, `block` or `null` (= `mode`) | `null` |
| `rate_limit_priority` | Rule priority, must not clash with a managed group | `1` |
| `enable_logging` | Log to CloudWatch (filtered) | `true` |
| `log_retention_days` | Log group retention | `14` |
| `log_kms_key_arn` | Optional KMS key for the log group (policy must allow CloudWatch Logs) | `null` |
| `create_log_resource_policy` | Create the CloudWatch Logs resource policy (account limit: 10 per region) | `true` |
| `tags` | Tags | `{}` |

## Outputs

`web_acl_arn`, `web_acl_id`, `web_acl_name`, `log_group_name` (null when logging is off), `log_group_arn` (null when logging is off), `mode`.

## Permissions for the caller

`wafv2:*` (web ACL, association, logging configuration), `elasticloadbalancing:SetWebAcl`, and for logging `logs:*` on the log group plus `logs:PutResourcePolicy`, `logs:DescribeResourcePolicies` and `logs:CreateLogDelivery`.

## Cost

Per web ACL: $5 a month, plus $1 a month per rule (rate rule and each managed group, so $3 with the defaults), plus $0.60 per million requests inspected. About $9 a month at 2 million requests and about $13 at 8 million. Logs: CloudWatch ingest $0.50 per GB; with the filter this is typically $0.50 to $2 a month (unfiltered logging at about 10 million requests would be around $7). Managed groups used as rules add no extra fee beyond the per-rule price (Bot Control and Account Takeover Prevention do, and are not used here).

## Rollback

A false positive in block mode: set `mode = "count"` (one-line change through the normal PR and pipeline). To remove WAF completely, remove the module call; the association is destroyed first. Rolling back a consumer to the previous module tag is not applicable to a first release (remove the module call instead).
