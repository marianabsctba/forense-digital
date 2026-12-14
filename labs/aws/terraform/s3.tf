# ----------------------------- KMS das evidências ----------------------------
# Chave própria do caso: quem não tiver permissão nela não lê a evidência,
# mesmo com acesso ao bucket. Cada uso da chave também aparece no CloudTrail.

resource "aws_kms_key" "evidence" {
  description             = "Chave das evidencias do caso ${var.case_id} (lab forense)"
  deletion_window_in_days = 7
  enable_key_rotation     = true
}

resource "aws_kms_alias" "evidence" {
  name          = "alias/lab-forense-evidencias-${local.case_lower}"
  target_key_id = aws_kms_key.evidence.key_id
}

# ----------------------------- S3 de evidências ------------------------------
# Object Lock em modo GOVERNANCE: cada versão gravada fica imutável pelo prazo
# de retenção. Nem a vítima, nem a estação forense, nem um aluno distraído
# conseguem apagar ou sobrescrever a prova. GOVERNANCE (e não COMPLIANCE) para
# que o administrador da conta ainda consiga limpar o lab no fim da aula.

resource "aws_s3_bucket" "evidence" {
  bucket              = "lab-forense-evidencias-${local.case_lower}-${local.account_id}"
  object_lock_enabled = true
  force_destroy       = true # o provedor usa BypassGovernanceRetention; NÃO use assim em produção
}

resource "aws_s3_bucket_versioning" "evidence" {
  bucket = aws_s3_bucket.evidence.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_object_lock_configuration" "evidence" {
  bucket = aws_s3_bucket.evidence.id
  rule {
    default_retention {
      mode = "GOVERNANCE"
      days = var.evidence_retention_days
    }
  }
  depends_on = [aws_s3_bucket_versioning.evidence]
}

resource "aws_s3_bucket_server_side_encryption_configuration" "evidence" {
  bucket = aws_s3_bucket.evidence.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.evidence.arn
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_public_access_block" "evidence" {
  bucket                  = aws_s3_bucket.evidence.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# Só aceita conexão cifrada (TLS). Evidência não trafega em texto aberto.
resource "aws_s3_bucket_policy" "evidence" {
  bucket = aws_s3_bucket.evidence.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "SomenteTLS"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource  = [aws_s3_bucket.evidence.arn, "${aws_s3_bucket.evidence.arn}/*"]
      Condition = { Bool = { "aws:SecureTransport" = "false" } }
    }]
  })
  depends_on = [aws_s3_bucket_public_access_block.evidence]
}

# ----------------------------- S3 de dados da "empresa" ----------------------
# Bucket que o atacante lê com a chave do svc-backup-prod (scripts/simular-ataque.ps1).
# Com os eventos de dados do CloudTrail ligados, cada GetObject vira evidência
# de exfiltração. Todo o conteúdo é FICTÍCIO e marcado como LAB.

resource "aws_s3_bucket" "data" {
  bucket        = "lab-forense-dados-${local.case_lower}-${local.account_id}"
  force_destroy = true
  tags          = { Role = "victim-data" }
}

resource "aws_s3_bucket_public_access_block" "data" {
  bucket                  = aws_s3_bucket.data.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

locals {
  cidades = ["Curitiba", "Sao Paulo", "Recife", "Porto Alegre", "Belo Horizonte"]

  clientes_csv = join("\n", concat(
    ["# LAB-ARTIFACT: dados ficticios do laboratorio forense (nenhuma pessoa real)",
    "id,nome,email,cidade,valor_ultimo_pedido"],
    [for i in range(1, 201) : format("%04d,Cliente Ficticio %04d,cliente%04d@exemplo.invalid,%s,%d.%02d",
    i, i, i, local.cidades[i % 5], (i * 37) % 900 + 50, (i * 13) % 100)]
  ))
}

resource "aws_s3_object" "clientes" {
  bucket       = aws_s3_bucket.data.id
  key          = "exportacoes/clientes-2025-11.csv"
  content      = "${local.clientes_csv}\n"
  content_type = "text/csv"
}

resource "aws_s3_object" "backup_sql" {
  bucket       = aws_s3_bucket.data.id
  key          = "backups/loja-db-2025-11-17.sql"
  content      = <<-SQL
    -- LAB-ARTIFACT: dump ficticio do laboratorio forense (sem dados reais)
    CREATE TABLE pedidos (id INT, cliente_id INT, valor DECIMAL(10,2), criado_em TIMESTAMP);
    INSERT INTO pedidos VALUES (1, 17, 129.90, '2025-11-17 10:02:11');
    INSERT INTO pedidos VALUES (2, 42, 59.00, '2025-11-17 10:15:48');
    INSERT INTO pedidos VALUES (3, 108, 812.35, '2025-11-17 11:40:03');
  SQL
  content_type = "application/sql"
}

resource "aws_s3_object" "leia" {
  bucket       = aws_s3_bucket.data.id
  key          = "LEIA-LAB.txt"
  content      = "Bucket do laboratorio de forense digital (caso ${var.case_id}). Todo o conteudo e ficticio.\n"
  content_type = "text/plain"
}
