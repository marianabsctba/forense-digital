# ----------------------------- IAM das instâncias ----------------------------
# Antes a vítima e a estação forense dividiam o mesmo papel, com leitura e
# escrita no bucket de evidências: a máquina comprometida podia mexer na prova.
# Agora cada uma tem o seu papel, com o mínimo necessário.

locals {
  ec2_trust = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
    }]
  })
  ssm_core_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# ---------- Vítima: SSM + envio do dump de memória, sem ler nem apagar ------

resource "aws_iam_role" "victim" {
  name               = "lab-forense-victim-${var.case_id}"
  assume_role_policy = local.ec2_trust
}

resource "aws_iam_role_policy_attachment" "victim_ssm" {
  role       = aws_iam_role.victim.name
  policy_arn = local.ssm_core_arn
}

# Na prática o perito sobe o dump direto da máquina comprometida, então ela
# precisa gravar. Mas só no prefixo memoria/, sem listar, ler ou apagar. Com o
# Object Lock, uma regravação vira nova versão e a anterior continua intacta.
# kms:Decrypt é exigido pelo S3 no upload em partes (multipart) com SSE-KMS;
# sem s3:GetObject ele não dá leitura de nada.
resource "aws_iam_role_policy" "victim_evidence_put" {
  name = "evidence-put-memoria"
  role = aws_iam_role.victim.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:PutObject", "s3:AbortMultipartUpload"]
        Resource = "${aws_s3_bucket.evidence.arn}/memoria/*"
      },
      {
        Effect   = "Allow"
        Action   = ["kms:GenerateDataKey", "kms:Decrypt"]
        Resource = aws_kms_key.evidence.arn
      }
    ]
  })
}

resource "aws_iam_instance_profile" "victim" {
  name = "lab-forense-victim-${var.case_id}"
  role = aws_iam_role.victim.name
}

# ---------- Estação forense: SSM + leitura e escrita de evidências ----------

resource "aws_iam_role" "forensic" {
  name               = "lab-forense-forensic-${var.case_id}"
  assume_role_policy = local.ec2_trust
}

resource "aws_iam_role_policy_attachment" "forensic_ssm" {
  role       = aws_iam_role.forensic.name
  policy_arn = local.ssm_core_arn
}

resource "aws_iam_role_policy" "forensic_evidence" {
  name = "evidence-rw"
  role = aws_iam_role.forensic.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [
        {
          Effect = "Allow"
          Action = [
            "s3:PutObject", "s3:GetObject", "s3:GetObjectVersion",
            "s3:GetObjectRetention", "s3:ListBucket", "s3:ListBucketVersions",
            "s3:AbortMultipartUpload"
          ]
          Resource = [aws_s3_bucket.evidence.arn, "${aws_s3_bucket.evidence.arn}/*"]
        },
        {
          Effect   = "Allow"
          Action   = ["kms:GenerateDataKey", "kms:Decrypt", "kms:Encrypt"]
          Resource = aws_kms_key.evidence.arn
        }
      ],
      # Leitura dos arquivos originais do CloudTrail (com os digests de integridade)
      var.enable_cloudtrail ? [{
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:ListBucket"]
        Resource = [aws_s3_bucket.trail[0].arn, "${aws_s3_bucket.trail[0].arn}/*"]
      }] : []
    )
  })
}

resource "aws_iam_instance_profile" "forensic" {
  name = "lab-forense-forensic-${var.case_id}"
  role = aws_iam_role.forensic.name
}

# --------------- Persistência IAM do "atacante" (para CloudTrail) -----------
# Simula a conta de serviço criada pelo atacante, com nome que parece legítimo
# (técnica real de blending). A política dá leitura no bucket de dados, para
# que a exfiltração do simular-ataque.ps1 funcione e deixe rastro.
#
# A chave de acesso NÃO é mais criada aqui: no Terraform o segredo ficava em
# texto aberto no .tfstate. Quem cria a chave é o simular-ataque.ps1, o que
# ainda gera um CreateAccessKey real no CloudTrail. As chaves criadas fora do
# Terraform são apagadas pelo scripts/destruir-lab.ps1 antes do destroy.
#
# force_destroy fica DESLIGADO de propósito: com ele, o provedor tenta também
# iam:DeleteLoginProfile, que o plano gratuito da AWS nega por SCP, e o destroy
# trava neste usuário mesmo ele não tendo senha de console.

resource "aws_iam_user" "persistence" {
  name          = "svc-backup-prod"
  force_destroy = false
  tags          = { Note = "LAB-ARTIFACT" }
}

resource "aws_iam_user_policy" "persistence" {
  name = "backup-readonly"
  user = aws_iam_user.persistence.name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:ListAllMyBuckets"]
        Resource = "*"
      },
      {
        Effect   = "Allow"
        Action   = ["s3:ListBucket", "s3:GetObject"]
        Resource = [aws_s3_bucket.data.arn, "${aws_s3_bucket.data.arn}/*"]
      }
    ]
  })
}
