# =============================================================================
# Laboratório de Forense Digital em Nuvem (AWS) — Infraestrutura
# Cenário: comprometimento de servidor web em EC2 (artefatos INERTES de LAB)
# -----------------------------------------------------------------------------
# ATENÇÃO: provisiona recursos pagos. Use conta de treinamento, configure
# AWS Budgets antes e rode `terraform destroy` ao final (ver README).
# =============================================================================

terraform {
  required_version = ">= 1.4"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.region
}

# ----------------------------- Variáveis -------------------------------------

variable "region" {
  description = "Região AWS (sa-east-1 = São Paulo; us-east-1 = mais barato)"
  type        = string
  default     = "sa-east-1"
}

variable "case_id" {
  description = "Identificador do caso (vai nas tags e nomes)"
  type        = string
  default     = "INC-001"
}

variable "lab_cidr" {
  description = "CIDR autorizado a acessar a app web do laboratório (use o IP da sala). NUNCA 0.0.0.0/0."
  type        = string
  # Exemplo: "203.0.113.25/32" — SUBSTITUA pelo IP público da turma.
}

variable "instance_type_victim" {
  type    = string
  default = "t3.micro" # Free tier (750h/mês no 1º ano) — 1 vCPU, 1 GB RAM
}

variable "instance_type_forensic" {
  type    = string
  default = "t3.micro" # Free tier — atenção: Plaso via Docker pode sofrer com só 1 GB RAM.
  # Se precisar de mais RAM (dumps grandes, timeline completa), suba para t3.small ou t3.medium.
}

variable "enable_cloudtrail" {
  description = "Criar um Trail dedicado. Defina false se a conta já tiver um trail de organização."
  type        = bool
  default     = true
}

variable "enable_flow_logs" {
  type    = bool
  default = true
}

variable "enable_guardduty" {
  description = "Habilitar GuardDuty. Defina false se já estiver habilitado na conta (evita erro)."
  type        = bool
  default     = true
}

# ----------------------------- Dados base ------------------------------------

data "aws_caller_identity" "current" {}

data "aws_vpc" "default" {
  default = true
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
}

# Pega a primeira subnet e sua AZ (vítima e perícia ficam na MESMA AZ
# para que o volume copiado possa ser anexado à estação forense).
data "aws_subnet" "lab" {
  id = tolist(data.aws_subnets.default.ids)[0]
}

# AMI Ubuntu 22.04 (Canonical)
data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]
  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"]
  }
}

# ----------------------------- S3 de evidências ------------------------------

resource "aws_s3_bucket" "evidence" {
  bucket        = "lab-forense-evidencias-${lower(var.case_id)}-${data.aws_caller_identity.current.account_id}"
  force_destroy = true # facilita o destroy do lab; NÃO use assim em produção
  tags          = { Case = var.case_id, Purpose = "forensics-lab" }
}

resource "aws_s3_bucket_versioning" "evidence" {
  bucket = aws_s3_bucket.evidence.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_public_access_block" "evidence" {
  bucket                  = aws_s3_bucket.evidence.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# ----------------------------- IAM das instâncias ----------------------------

resource "aws_iam_role" "instance" {
  name = "lab-forense-instance-${var.case_id}"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
    }]
  })
}

# SSM para acesso sem SSH e para capturar memória via Session Manager
resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.instance.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# Escrita no bucket de evidências (para enviar dump de memória / coletas)
resource "aws_iam_role_policy" "evidence_write" {
  name = "evidence-write"
  role = aws_iam_role.instance.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["s3:PutObject", "s3:GetObject", "s3:ListBucket"]
      Resource = [aws_s3_bucket.evidence.arn, "${aws_s3_bucket.evidence.arn}/*"]
    }]
  })
}

resource "aws_iam_instance_profile" "instance" {
  name = "lab-forense-instance-${var.case_id}"
  role = aws_iam_role.instance.name
}

# ----------------------------- Security Groups -------------------------------

# SG inicial da vítima: app web exposta APENAS ao CIDR da sala. Egress liberado.
resource "aws_security_group" "victim_initial" {
  name        = "lab-victim-initial-${var.case_id}"
  description = "SG inicial da vitima (app web restrita ao CIDR da sala)"
  vpc_id      = data.aws_vpc.default.id

  ingress {
    description = "HTTP da sala"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = [var.lab_cidr]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
  tags = { Case = var.case_id }
}

# SG de QUARENTENA: sem ingress; egress só 443 (mantém SSM e S3 vivos,
# corta o beacon de C2 e a porta do "minerador"). Aplicado pelos alunos na Fase 2.
resource "aws_security_group" "quarantine" {
  name        = "lab-quarantine-${var.case_id}"
  description = "Quarentena: bloqueia tudo exceto egress 443 (SSM/S3)"
  vpc_id      = data.aws_vpc.default.id

  egress {
    description = "HTTPS (SSM/S3) apenas"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  tags = { Case = var.case_id, Role = "quarantine" }
}

# SG da estação forense: sem ingress (acesso via SSM); egress liberado.
resource "aws_security_group" "forensic" {
  name        = "lab-forensic-${var.case_id}"
  description = "Estacao forense (acesso via SSM)"
  vpc_id      = data.aws_vpc.default.id

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
  tags = { Case = var.case_id }
}

# ----------------------------- Instâncias ------------------------------------

resource "aws_instance" "victim" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.instance_type_victim
  subnet_id              = data.aws_subnet.lab.id
  iam_instance_profile   = aws_iam_instance_profile.instance.name
  vpc_security_group_ids = [aws_security_group.victim_initial.id]
  user_data              = file("${path.module}/../scripts/userdata-victim.sh")

  # Proteção contra terminação: começa ligada; aluno desabilita na contenção.
  disable_api_termination = true

  root_block_device {
    volume_size = 12
    volume_type = "gp3"
  }
  tags = { Name = "victim-web-${var.case_id}", Case = var.case_id, Role = "victim" }
}

resource "aws_instance" "forensic" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.instance_type_forensic
  subnet_id              = data.aws_subnet.lab.id # mesma AZ da vítima
  iam_instance_profile   = aws_iam_instance_profile.instance.name
  vpc_security_group_ids = [aws_security_group.forensic.id]
  user_data              = file("${path.module}/../scripts/userdata-forensic.sh")

  root_block_device {
    volume_size = 20 # 12 (vítima) + 20 (forense) = 32 GB — cabe no free tier (30 GB gp3/mês)
    volume_type = "gp3"
  }
  tags = { Name = "forensic-ws-${var.case_id}", Case = var.case_id, Role = "forensic" }
}

# --------------- Artefato de persistência IAM (INERTE, para CloudTrail) ------
# Simula a "persistência na conta" criada pelo atacante. É um usuário sem
# permissões; serve só como IOC em CloudTrail (CreateUser/CreateAccessKey)
# e em `aws iam list-users`. Removido no destroy.

resource "aws_iam_user" "persistence" {
  name = "svc-backup-prod" # nome que parece legítimo (técnica real de blending)
  tags = { Note = "LAB-ARTIFACT", Case = var.case_id }
}

resource "aws_iam_access_key" "persistence" {
  user = aws_iam_user.persistence.name
}

# ----------------------------- CloudTrail (opcional) -------------------------

resource "aws_s3_bucket" "trail" {
  count         = var.enable_cloudtrail ? 1 : 0
  bucket        = "lab-forense-cloudtrail-${lower(var.case_id)}-${data.aws_caller_identity.current.account_id}"
  force_destroy = true
}

resource "aws_s3_bucket_policy" "trail" {
  count  = var.enable_cloudtrail ? 1 : 0
  bucket = aws_s3_bucket.trail[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AWSCloudTrailAclCheck"
        Effect    = "Allow"
        Principal = { Service = "cloudtrail.amazonaws.com" }
        Action    = "s3:GetBucketAcl"
        Resource  = aws_s3_bucket.trail[0].arn
      },
      {
        Sid       = "AWSCloudTrailWrite"
        Effect    = "Allow"
        Principal = { Service = "cloudtrail.amazonaws.com" }
        Action    = "s3:PutObject"
        Resource  = "${aws_s3_bucket.trail[0].arn}/AWSLogs/${data.aws_caller_identity.current.account_id}/*"
        Condition = { StringEquals = { "s3:x-amz-acl" = "bucket-owner-full-control" } }
      }
    ]
  })
}

resource "aws_cloudtrail" "lab" {
  count                         = var.enable_cloudtrail ? 1 : 0
  name                          = "lab-forense-${var.case_id}"
  s3_bucket_name                = aws_s3_bucket.trail[0].id
  include_global_service_events = true
  is_multi_region_trail         = true
  enable_logging                = true
  depends_on                    = [aws_s3_bucket_policy.trail]
}

# ----------------------------- VPC Flow Logs (opcional) ----------------------

resource "aws_cloudwatch_log_group" "flow" {
  count             = var.enable_flow_logs ? 1 : 0
  name              = "/lab-forense/${var.case_id}/vpc-flow-logs"
  retention_in_days = 7
}

resource "aws_iam_role" "flow" {
  count = var.enable_flow_logs ? 1 : 0
  name  = "lab-forense-flowlogs-${var.case_id}"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "vpc-flow-logs.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "flow" {
  count = var.enable_flow_logs ? 1 : 0
  name  = "publish"
  role  = aws_iam_role.flow[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["logs:CreateLogStream", "logs:PutLogEvents", "logs:DescribeLogStreams"]
      Resource = "*"
    }]
  })
}

resource "aws_flow_log" "lab" {
  count           = var.enable_flow_logs ? 1 : 0
  iam_role_arn    = aws_iam_role.flow[0].arn
  log_destination = aws_cloudwatch_log_group.flow[0].arn
  traffic_type    = "ALL"
  vpc_id          = data.aws_vpc.default.id
}

# ----------------------------- GuardDuty (opcional) --------------------------

resource "aws_guardduty_detector" "lab" {
  count  = var.enable_guardduty ? 1 : 0
  enable = true
}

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

output "forensic_instance_id" {
  value = aws_instance.forensic.id
}

output "evidence_bucket" {
  value = aws_s3_bucket.evidence.id
}

output "quarantine_sg_id" {
  value = aws_security_group.quarantine.id
}

output "availability_zone" {
  value = data.aws_subnet.lab.availability_zone
}

output "iam_persistence_artifact" {
  value = "Usuário IAM '${aws_iam_user.persistence.name}' criado como IOC (ver CloudTrail)."
}
