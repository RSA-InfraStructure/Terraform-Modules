# Throwaway example. Validates the module; it is not applied anywhere.
# Placeholder ARN: replace it with the ARN from module.alb.alb_arn.

terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = "us-east-2"

  # Offline validate/plan of the example only.
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
  access_key                  = "example"
  secret_key                  = "example"
}

module "waf" {
  source = "../.."

  name    = "example-app"
  alb_arn = "arn:aws:elasticloadbalancing:us-east-2:123456789012:loadbalancer/app/example/0123456789abcdef"

  mode = "count"

  managed_rule_groups = {
    common = {
      name                  = "AWSManagedRulesCommonRuleSet"
      priority              = 10
      rule_action_overrides = { SizeRestrictions_BODY = "count" }
    }
    known_bad_inputs = {
      name     = "AWSManagedRulesKnownBadInputsRuleSet"
      priority = 20
    }
  }

  rate_limit = 2000

  tags = { app = "example", env = "dev", owner = "devops", managed-by = "terraform" }
}

output "web_acl_arn" {
  value = module.waf.web_acl_arn
}
