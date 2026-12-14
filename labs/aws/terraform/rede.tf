# ----------------------------- Rede própria ----------------------------------
# Antes o lab usava a VPC padrão da conta e falhava se ela tivesse sido apagada.
# Agora cria uma VPC isolada, com uma sub-rede pública e sem NAT (custo zero).
# Vítima e estação forense ficam na MESMA AZ para que o volume copiado do
# snapshot possa ser anexado à estação forense.

data "aws_availability_zones" "available" {
  state = "available"
  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

locals {
  az = data.aws_availability_zones.available.names[0]
}

resource "aws_vpc" "lab" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "lab-forense-${var.case_id}" }
}

# O security group padrão da VPC fica sem nenhuma regra: nada usa ele por engano.
resource "aws_default_security_group" "lab" {
  vpc_id = aws_vpc.lab.id
  tags   = { Name = "lab-forense-default-vazio-${var.case_id}" }
}

resource "aws_internet_gateway" "lab" {
  vpc_id = aws_vpc.lab.id
  tags   = { Name = "lab-forense-${var.case_id}" }
}

resource "aws_subnet" "lab" {
  vpc_id                  = aws_vpc.lab.id
  cidr_block              = cidrsubnet(var.vpc_cidr, 8, 1)
  availability_zone       = local.az
  map_public_ip_on_launch = true # sem NAT: o SSM e o apt saem pelo IP público
  tags                    = { Name = "lab-forense-publica-${var.case_id}" }
}

resource "aws_route_table" "lab" {
  vpc_id = aws_vpc.lab.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.lab.id
  }
  tags = { Name = "lab-forense-${var.case_id}" }
}

resource "aws_route_table_association" "lab" {
  subnet_id      = aws_subnet.lab.id
  route_table_id = aws_route_table.lab.id
}

# ----------------------------- Security Groups -------------------------------

# SG inicial da vítima: app web exposta APENAS ao CIDR da sala. Egress liberado.
resource "aws_security_group" "victim_initial" {
  name        = "lab-victim-initial-${var.case_id}"
  description = "SG inicial da vitima (app web restrita ao CIDR da sala)"
  vpc_id      = aws_vpc.lab.id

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
}

# SG de QUARENTENA: sem ingress; egress só 443 (mantém SSM e S3 vivos,
# corta o beacon de C2 e a porta do "minerador"). Aplicado pelos alunos na Fase 2.
resource "aws_security_group" "quarantine" {
  name        = "lab-quarantine-${var.case_id}"
  description = "Quarentena: bloqueia tudo exceto egress 443 (SSM/S3)"
  vpc_id      = aws_vpc.lab.id

  egress {
    description = "HTTPS (SSM/S3) apenas"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  tags = { Role = "quarantine" }
}

# SG da estação forense: sem ingress (acesso via SSM); egress liberado.
resource "aws_security_group" "forensic" {
  name        = "lab-forensic-${var.case_id}"
  description = "Estacao forense (acesso via SSM)"
  vpc_id      = aws_vpc.lab.id

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}
