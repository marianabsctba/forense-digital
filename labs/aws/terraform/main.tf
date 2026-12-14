# =============================================================================
# Laboratório de Forense Digital em Nuvem (AWS): versões e provedor
# Cenário: comprometimento de servidor web em EC2 (artefatos INERTES de LAB)
# -----------------------------------------------------------------------------
# ATENÇÃO: provisiona recursos pagos. Use conta de treinamento, configure
# AWS Budgets antes e rode ../scripts/destruir-lab.ps1 ao final (ver README).
#
# A infraestrutura está dividida por assunto:
#   main.tf       versões, provedor e dados da conta
#   variables.tf  variáveis do laboratório
#   rede.tf       VPC própria, sub-rede, rotas e security groups
#   s3.tf         bucket de evidências (Object Lock + KMS) e bucket de dados
#   iam.tf        papéis das instâncias e usuário IAM de persistência
#   ec2.tf        vítima Linux, vítima Windows (opcional) e estação forense
#   logs.tf       CloudTrail, VPC Flow Logs e GuardDuty
#   outputs.tf    saídas usadas no roteiro e nos scripts de coleta
# =============================================================================

terraform {
  # Versão fixada: o .terraform.lock.hcl vai para o Git e garante o mesmo
  # provedor em todas as máquinas da turma.
  required_version = ">= 1.5.0, < 2.0.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.80"
    }
  }
}

provider "aws" {
  region = var.region

  # Toda peça do lab recebe estas tags. É o que permite ao destruir-lab.ps1
  # achar o que sobrou (snapshots e volumes criados pelos alunos).
  default_tags {
    tags = {
      Case      = var.case_id
      Purpose   = "forensics-lab"
      ManagedBy = "terraform"
    }
  }
}

data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  case_lower = lower(var.case_id)
}
