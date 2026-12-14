# =============================================================================
# 04-coleta-nuvem.ps1: Fase 3: Aquisição do plano de controle da nuvem (Caso INC-001)
# -----------------------------------------------------------------------------
# Complementa o 03-coleta-logs. Aquele exporta o Event history (que NÃO traz
# eventos de dados e só guarda 90 dias). Este coleta o que falta para provar
# autoria e integridade na conta AWS:
#   1. Quem está coletando (identidade do perito na AWS)
#   2. Arquivos ORIGINAIS do CloudTrail no S3, com os digests assinados, e o
#      resultado de `aws cloudtrail validate-logs` (prova de que nada foi
#      alterado ou apagado). Inclui os eventos de dados do S3 (GetObject da
#      exfiltração), que só existem nesses arquivos.
#   3. Estado do IAM: relatório de credenciais, autorizações da conta e as
#      chaves do usuário suspeito, com último uso
#   4. Estado de EC2 e rede: instâncias, security groups, volumes, snapshots
#      e configuração dos Flow Logs
#   5. Estado do bucket de evidências: versões, retenção do Object Lock e
#      criptografia
# Cada arquivo recebe SHA-256 no custody.csv, e o lote inteiro sobe para
# s3://<bucket>/nuvem/<timestamp>/ junto com um manifesto.
#
# Se as variáveis abaixo ficarem com XXXX, o script tenta lê-las do
# `terraform output` em $TERRAFORM_DIR.
# =============================================================================

# ------ VARIÁVEIS -----------------------------------------------------------
$CASE_ID          = "INC-001"
$EVIDENCE_BUCKET  = "lab-forense-evidencias-inc-001-XXXXXXXXXXXX"
$TRAIL_BUCKET     = "lab-forense-cloudtrail-inc-001-XXXXXXXXXXXX"
$TRAIL_ARN        = "arn:aws:cloudtrail:sa-east-1:XXXXXXXXXXXX:trail/lab-forense-INC-001"
$VPC_ID           = "vpc-XXXXXXXXXXXXXXXXX"
$SUSPECT_USER     = "svc-backup-prod"
$REGION           = "sa-east-1"
$OPERATOR         = $env:USERNAME
$TERRAFORM_DIR    = Join-Path $PSScriptRoot "..\..\labs\aws\terraform"

# Janela do incidente (UTC): ajuste conforme o cenário
$START_TIME       = (Get-Date).ToUniversalTime().AddDays(-1)

# ------ Preparação ----------------------------------------------------------
$ErrorActionPreference = "Stop"

if ($EVIDENCE_BUCKET -match "XXXX" -and (Test-Path $TERRAFORM_DIR)) {
    Write-Host "==> Lendo valores do terraform output..."
    Push-Location $TERRAFORM_DIR
    try { $tf = terraform output -json | Out-String | ConvertFrom-Json } finally { Pop-Location }
    $CASE_ID         = $tf.case_id.value
    $EVIDENCE_BUCKET = $tf.evidence_bucket.value
    $TRAIL_BUCKET    = $tf.cloudtrail_bucket.value
    $TRAIL_ARN       = $tf.cloudtrail_arn.value
    $VPC_ID          = $tf.vpc_id.value
    $REGION          = $tf.region.value
}
if ($EVIDENCE_BUCKET -match "XXXX") { throw "Preencha as variáveis no topo do script (ou rode de dentro do repositório com o lab aplicado)." }

$TS         = (Get-Date).ToUniversalTime().ToString("yyyyMMddTHHmmssZ")
$OUTPUT_DIR = "$env:USERPROFILE\forense\$CASE_ID\nuvem\$TS"
New-Item -ItemType Directory -Force -Path $OUTPUT_DIR | Out-Null
$CUSTODY = "$env:USERPROFILE\forense\$CASE_ID\custody.csv"
if (-not (Test-Path $CUSTODY)) {
    "timestamp,fase,item,path,size_bytes,sha256,operador" | Out-File $CUSTODY -Encoding utf8
}

function Log-Custody($fase, $item, $path) {
    $ts = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    $size = (Get-Item $path).Length
    $hash = (Get-FileHash $path -Algorithm SHA256).Hash.ToLower()
    "$ts,$fase,$item,$path,$size,$hash,$OPERATOR" | Out-File $CUSTODY -Append -Encoding utf8
    Write-Host "   [custódia] $item :: SHA-256 = $hash"
}

# Roda o AWS CLI e grava a saída num arquivo. Falha de um item não derruba a coleta.
function Save-Aws($arquivo, [string[]]$AwsArgs) {
    $destino = Join-Path $OUTPUT_DIR $arquivo
    $prev = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $saida = & aws @AwsArgs --region $REGION --output json 2>&1
    $codigo = $LASTEXITCODE
    $ErrorActionPreference = $prev
    if ($codigo -ne 0) {
        Write-Host "   ⚠ $arquivo não coletado: $($saida | Out-String)" -ForegroundColor Yellow
        return
    }
    $saida | Out-File $destino -Encoding utf8
    Log-Custody "aquisicao-nuvem" $arquivo $destino
}

# ------ Validações ----------------------------------------------------------
Write-Host "==> Validando credenciais AWS..."
aws sts get-caller-identity --query Account --output text | Out-Null
if ($LASTEXITCODE -ne 0) { throw "AWS CLI não autenticado." }

# ==========================================================================
# 1) IDENTIDADE DO COLETOR
# ==========================================================================
Write-Host "`n==> [1/5] Identidade de quem coleta"
Save-Aws "coletor-identidade.json" @("sts", "get-caller-identity")

# ==========================================================================
# 2) CLOUDTRAIL: ARQUIVOS ORIGINAIS + VALIDAÇÃO DE INTEGRIDADE
# ==========================================================================
Write-Host "`n==> [2/5] Arquivos originais do CloudTrail"
if ($TRAIL_BUCKET -like "desativado*") {
    Write-Host "   ⚠ Trail do lab desativado. Pulando." -ForegroundColor Yellow
} else {
    $ctDir = Join-Path $OUTPUT_DIR "cloudtrail-original"
    aws s3 sync "s3://$TRAIL_BUCKET/AWSLogs/" $ctDir --region $REGION --only-show-errors
    $arquivos = @(Get-ChildItem -Recurse -File $ctDir -ErrorAction SilentlyContinue)
    Write-Host "   Arquivos baixados: $($arquivos.Count) (logs .json.gz e digests)"
    foreach ($a in $arquivos) { Log-Custody "aquisicao-nuvem" ("cloudtrail/" + $a.Name) $a.FullName }

    # Digests saem de hora em hora: em um lab recém-criado pode não haver nenhum ainda.
    Write-Host "   Validando integridade (validate-logs)..."
    $valOut = Join-Path $OUTPUT_DIR "cloudtrail-validate-logs.txt"
    $prev = $ErrorActionPreference; $ErrorActionPreference = "Continue"
    aws cloudtrail validate-logs --trail-arn $TRAIL_ARN --region $REGION `
        --start-time $START_TIME.ToString("yyyy-MM-ddTHH:mm:ssZ") --verbose 2>&1 | Out-File $valOut -Encoding utf8
    $ErrorActionPreference = $prev
    Get-Content $valOut -Tail 6 | ForEach-Object { Write-Host "   $_" }
    Log-Custody "aquisicao-nuvem" "cloudtrail-validate-logs" $valOut
}

# ==========================================================================
# 3) IAM
# ==========================================================================
Write-Host "`n==> [3/5] Estado do IAM"
aws iam generate-credential-report --output text | Out-Null
for ($i = 0; $i -lt 10; $i++) {
    $estado = aws iam generate-credential-report --query State --output text
    if ($estado -eq "COMPLETE") { break }
    Start-Sleep -Seconds 3
}
$b64 = aws iam get-credential-report --query Content --output text
$crOut = Join-Path $OUTPUT_DIR "iam-credential-report.csv"
[IO.File]::WriteAllBytes($crOut, [Convert]::FromBase64String($b64))
Log-Custody "aquisicao-nuvem" "iam-credential-report.csv" $crOut

Save-Aws "iam-account-authorization-details.json" @("iam", "get-account-authorization-details")
Save-Aws "iam-$SUSPECT_USER-access-keys.json"    @("iam", "list-access-keys", "--user-name", $SUSPECT_USER)

$chaves = aws iam list-access-keys --user-name $SUSPECT_USER --query "AccessKeyMetadata[].AccessKeyId" --output text 2>$null
foreach ($k in (($chaves -split "\s+") | Where-Object { $_ -like "AKIA*" })) {
    Save-Aws "iam-access-key-last-used-$k.json" @("iam", "get-access-key-last-used", "--access-key-id", $k)
}

# ==========================================================================
# 4) EC2 E REDE
# ==========================================================================
Write-Host "`n==> [4/5] Estado de EC2 e rede"
Save-Aws "ec2-instances.json"       @("ec2", "describe-instances", "--filters", "Name=tag:Case,Values=$CASE_ID")
Save-Aws "ec2-security-groups.json" @("ec2", "describe-security-groups", "--filters", "Name=vpc-id,Values=$VPC_ID")
Save-Aws "ec2-volumes.json"         @("ec2", "describe-volumes", "--filters", "Name=tag:Case,Values=$CASE_ID")
Save-Aws "ec2-snapshots.json"       @("ec2", "describe-snapshots", "--owner-ids", "self", "--filters", "Name=tag:Case,Values=$CASE_ID")
Save-Aws "ec2-flow-logs-config.json" @("ec2", "describe-flow-logs", "--filter", "Name=resource-id,Values=$VPC_ID")

# ==========================================================================
# 5) BUCKET DE EVIDÊNCIAS
# ==========================================================================
Write-Host "`n==> [5/5] Estado do bucket de evidências"
Save-Aws "s3-evidencias-versoes.json"     @("s3api", "list-object-versions", "--bucket", $EVIDENCE_BUCKET)
Save-Aws "s3-evidencias-object-lock.json" @("s3api", "get-object-lock-configuration", "--bucket", $EVIDENCE_BUCKET)
Save-Aws "s3-evidencias-criptografia.json" @("s3api", "get-bucket-encryption", "--bucket", $EVIDENCE_BUCKET)

# ==========================================================================
# MANIFESTO E ENVIO
# ==========================================================================
Write-Host "`n==> Gerando manifesto e enviando ao bucket de evidências"
$manifesto = Join-Path $OUTPUT_DIR "MANIFESTO.sha256"
Get-ChildItem -Recurse -File $OUTPUT_DIR | Where-Object { $_.FullName -ne $manifesto } | ForEach-Object {
    $rel = $_.FullName.Substring($OUTPUT_DIR.Length + 1).Replace("\", "/")
    "$((Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLower())  $rel"
} | Out-File $manifesto -Encoding ascii
Log-Custody "aquisicao-nuvem" "MANIFESTO.sha256" $manifesto

aws s3 cp $OUTPUT_DIR "s3://$EVIDENCE_BUCKET/nuvem/$TS/" --recursive --region $REGION --only-show-errors
if ($LASTEXITCODE -ne 0) { throw "Falha no envio ao bucket de evidências." }

Write-Host "`n✅ Coleta do plano de controle concluída." -ForegroundColor Green
Write-Host "   Pasta local: $OUTPUT_DIR"
Write-Host "   S3         : s3://$EVIDENCE_BUCKET/nuvem/$TS/ (imutável pelo Object Lock)"
Write-Host "   Custódia   : $CUSTODY"
Write-Host "   Conferência: no Linux, 'sha256sum -c MANIFESTO.sha256' dentro da pasta."
