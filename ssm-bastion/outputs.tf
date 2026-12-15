output "instance_id" {
  description = "Instance ID. Use it as the target of the SSM port-forwarding session."
  value       = aws_instance.this.id
}

output "security_group_id" {
  description = "Security group of the bastion. Add it to the database's allowed_security_group_ids."
  value       = aws_security_group.this.id
}

output "role_arn" {
  description = "ARN of the instance role."
  value       = aws_iam_role.this.arn
}

output "instance_arn" {
  description = "ARN of the instance. Use it to scope ssm:StartSession permissions."
  value       = aws_instance.this.arn
}

output "ami_id" {
  description = "AMI the instance was created from."
  value       = aws_instance.this.ami
}

output "private_ip" {
  description = "Private IPv4 address of the instance."
  value       = aws_instance.this.private_ip
}
