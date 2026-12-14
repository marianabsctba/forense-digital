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

  validation {
    condition     = can(regex("^[A-Za-z0-9-]{3,20}$", var.case_id))
    error_message = "case_id aceita letras, números e hífen (3 a 20 caracteres), porque entra no nome dos buckets."
  }
}

variable "lab_cidr" {
  description = "CIDR autorizado a acessar a app web do laboratório (use o IP da sala). NUNCA 0.0.0.0/0."
  type        = string
  # Exemplo: "203.0.113.25/32". SUBSTITUA pelo IP público da turma.

  validation {
    condition     = can(cidrhost(var.lab_cidr, 0)) && var.lab_cidr != "0.0.0.0/0"
    error_message = "lab_cidr precisa ser um CIDR válido e não pode ser 0.0.0.0/0."
  }
}

variable "vpc_cidr" {
  description = "Faixa da VPC própria do laboratório (não depende mais da VPC padrão da conta)."
  type        = string
  default     = "10.42.0.0/16"
}

variable "instance_type_victim" {
  type    = string
  default = "t3.micro" # Free tier (750h/mês no 1º ano): 1 vCPU, 1 GB RAM
}

variable "instance_type_forensic" {
  type    = string
  default = "t3.micro" # Free tier. Plaso via Docker pode sofrer com só 1 GB RAM.
  # Se precisar de mais RAM (dumps grandes, timeline completa), suba para t3.small ou t3.medium.
}

variable "victim_termination_protection" {
  description = "Proteção contra terminação da vítima. O destruir-lab.ps1 desliga antes do destroy."
  type        = bool
  default     = true
}

# ---------------------------- Vítima Windows ---------------------------------

variable "enable_windows_victim" {
  description = "Cria uma segunda vítima, Windows Server 2022, para treinar coleta com WinPmem e logs de evento."
  type        = bool
  default     = false
}

variable "instance_type_windows" {
  description = "Windows não roda bem com 1 GB. t3.small (2 GB) é o mínimo prático."
  type        = string
  default     = "t3.small"
}

# --------------------------- Bucket de evidências ----------------------------

variable "evidence_retention_days" {
  description = "Dias de retenção do Object Lock (modo GOVERNANCE) no bucket de evidências."
  type        = number
  default     = 1

  validation {
    condition     = var.evidence_retention_days >= 1 && var.evidence_retention_days <= 30
    error_message = "Use de 1 a 30 dias. Retenção longa atrasa a limpeza da conta de treinamento."
  }
}

# ------------------------------ Telemetria -----------------------------------

variable "enable_cloudtrail" {
  description = "Criar um Trail dedicado. Defina false se a conta já tiver um trail de organização."
  type        = bool
  default     = true
}

variable "enable_s3_data_events" {
  description = "Registrar no CloudTrail leitura e escrita de objetos nos buckets de dados e de evidências."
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
