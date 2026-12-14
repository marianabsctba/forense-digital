# ----------------------------- Saídas ----------------------------------------

output "victim_instance_id" {
  value = aws_instance.victim.id
}

output "victim_private_ip" {
  value = aws_instance.victim.private_ip
}

output "victim_public_ip" {
  value = aws_instance.victim.public_ip
}

output "victim_windows_instance_id" {
  value = var.enable_windows_victim ? aws_instance.victim_windows[0].id : "desativada (enable_windows_victim = false)"
}

output "forensic_instance_id" {
  value = aws_instance.forensic.id
}

output "evidence_bucket" {
  value = aws_s3_bucket.evidence.id
}

output "evidence_kms_key" {
  value = aws_kms_alias.evidence.name
}

output "data_bucket" {
  description = "Bucket com dados fictícios que o simular-ataque.ps1 exfiltra"
  value       = aws_s3_bucket.data.id
}

output "cloudtrail_bucket" {
  value = var.enable_cloudtrail ? aws_s3_bucket.trail[0].id : "desativado (enable_cloudtrail = false)"
}

output "cloudtrail_arn" {
  value = var.enable_cloudtrail ? aws_cloudtrail.lab[0].arn : "desativado (enable_cloudtrail = false)"
}

output "flow_log_group" {
  value = var.enable_flow_logs ? aws_cloudwatch_log_group.flow[0].name : "desativado (enable_flow_logs = false)"
}

output "quarantine_sg_id" {
  value = aws_security_group.quarantine.id
}

output "vpc_id" {
  value = aws_vpc.lab.id
}

output "availability_zone" {
  value = local.az
}

output "iam_persistence_artifact" {
  value = "Usuário IAM '${aws_iam_user.persistence.name}' criado como IOC. A chave de acesso é criada pelo scripts/simular-ataque.ps1."
}

output "region" {
  value = var.region
}

output "account_id" {
  value = local.account_id
}

output "case_id" {
  value = var.case_id
}
