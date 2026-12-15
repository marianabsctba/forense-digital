# =============================================================================
# 01-coleta-memoria.ps1  —  Fase 3: Aquisição de Memória (Caso INC-001)
# -----------------------------------------------------------------------------
# O que faz:
#   1. Instala/baixa AVML na vítima via SSM Session Manager
#   2. Executa AVML para gerar dump de memória em /tmp/memoria.lime
#   3. Calcula SHA-256 do dump NA vítima (antes de mover — preserva integridade)
#   4. Envia o dump para o bucket S3 de evidências
#   5. Baixa o dump para a máquina de controle e valida o hash
#   6. Registra tudo na cadeia de custódia (custody.csv)
#
# Pré-requisitos:
#   - AWS CLI configurado (aws sts get-caller-identity funcionando)
#   - Terraform já aplicado (você tem os outputs)
#   - Instância vítima RODANDO e com agente SSM ativo
#
# Autor: Professor Diego Bispo — Forense Digital em Cloud (AWS)
# =============================================================================

# ------ VARIÁVEIS — preencha com os outputs do terraform apply ---------------
$CASE_ID          = "INC-001"
$VICTIM_INSTANCE  = "i-XXXXXXXXXXXXXXXXX"   # <-- terraform output victim_instance_id
$EVIDENCE_BUCKET  = "lab-forense-evidencias-inc-001-XXXXXXXXXXXX"  # <-- terraform output evidence_bucket
$REGION           = "sa-east-1"
$OPERATOR         = $env:USERNAME           # quem coletou (para cadeia de custódia)
$OUTPUT_DIR       = "$env:USERPROFILE\forense\$CASE_ID"

# Se as variáveis acima ficarem com XXXX, o script lê os valores do
# `terraform output` do lab (não precisa copiar nada à mão).
$TERRAFORM_DIR    = Join-Path $PSScriptRoot "..\..\labs\aws\terraform"
if ($VICTIM_INSTANCE -match "XXXX" -and (Test-Path $TERRAFORM_DIR)) {
    Write-Host "==> Lendo valores do terraform output..."
    Push-Location $TERRAFORM_DIR
    try { $tf = terraform output -json | Out-String | ConvertFrom-Json } finally { Pop-Location }
    $CASE_ID         = $tf.case_id.value
    $VICTIM_INSTANCE = $tf.victim_instance_id.value
    $EVIDENCE_BUCKET = $tf.evidence_bucket.value
    $REGION          = $tf.region.value
    $OUTPUT_DIR      = "$env:USERPROFILE\forense\$CASE_ID"
    Write-Host "   Vítima: $VICTIM_INSTANCE | Região: $REGION"
}
if ($VICTIM_INSTANCE -match "XXXX") { throw "Preencha as variáveis no topo do script (ou rode com o lab aplicado)." }

# ------ Preparação ----------------------------------------------------------
$ErrorActionPreference = "Stop"
New-Item -ItemType Directory -Force -Path $OUTPUT_DIR | Out-Null
$CUSTODY = "$OUTPUT_DIR\custody.csv"
if (-not (Test-Path $CUSTODY)) {
    "timestamp,fase,item,path,size_bytes,sha256,operador" | Out-File $CUSTODY -Encoding utf8
}

function Log-Custody($fase, $item, $path, $size, $hash) {
    $ts = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    "$ts,$fase,$item,$path,$size,$hash,$OPERATOR" | Out-File $CUSTODY -Append -Encoding utf8
}

function Wait-SsmCommand($cmdId, $instance) {
    Write-Host "  Aguardando comando SSM $cmdId ..." -NoNewline
    do {
        Start-Sleep -Seconds 3
        $status = (aws ssm list-command-invocations --command-id $cmdId --details `
                   --region $REGION --query "CommandInvocations[0].Status" --output text)
        Write-Host "." -NoNewline
    } while ($status -eq "Pending" -or $status -eq "InProgress")
    Write-Host " [$status]"
    if ($status -ne "Success") {
        aws ssm list-command-invocations --command-id $cmdId --details --region $REGION `
            --query "CommandInvocations[0].CommandPlugins[0].Output" --output text
        throw "Comando SSM falhou com status: $status"
    }
}

# ------ Validações ----------------------------------------------------------
Write-Host "==> Validando credenciais AWS..."
aws sts get-caller-identity --query Account --output text | Out-Null
if ($LASTEXITCODE -ne 0) { throw "AWS CLI não autenticado. Rode 'aws configure'." }

Write-Host "==> Verificando instância $VICTIM_INSTANCE..."
$state = (aws ec2 describe-instances --instance-ids $VICTIM_INSTANCE `
          --region $REGION --query "Reservations[0].Instances[0].State.Name" --output text)
if ($state -ne "running") { throw "Instância não está rodando (estado: $state)" }

Write-Host "==> Verificando registro SSM..."
$ping = (aws ssm describe-instance-information `
         --filters "Key=InstanceIds,Values=$VICTIM_INSTANCE" `
         --region $REGION --query "InstanceInformationList[0].PingStatus" --output text)
if ($ping -ne "Online") { throw "Agente SSM não está online (estado: $ping)" }

$TS = (Get-Date).ToUniversalTime().ToString("yyyyMMddTHHmmssZ")
$DUMP_NAME = "memoria-$CASE_ID-$TS.lime"

# ------ Passo 1: Instalar AVML na vítima -----------------------------------
Write-Host "`n==> [1/5] Instalando AVML na vítima..."
$cmd = aws ssm send-command --instance-ids $VICTIM_INSTANCE `
    --document-name "AWS-RunShellScript" `
    --comment "Instalar AVML - Caso $CASE_ID" `
    --parameters 'commands=["curl -fsSL -o /tmp/avml https://github.com/microsoft/avml/releases/download/v0.21.0/avml","chmod +x /tmp/avml","/tmp/avml --version"]' `
    --region $REGION --output json | ConvertFrom-Json
Wait-SsmCommand $cmd.Command.CommandId $VICTIM_INSTANCE

# ------ Passo 2: Executar AVML — dump para /tmp/memoria.lime ---------------
Write-Host "`n==> [2/5] Capturando memória (pode levar 1-3 min)..."
$cmd = aws ssm send-command --instance-ids $VICTIM_INSTANCE `
    --document-name "AWS-RunShellScript" `
    --comment "Dump memoria AVML - Caso $CASE_ID" `
    --parameters "commands=[`"/tmp/avml acquire /tmp/$DUMP_NAME`",`"ls -lh /tmp/$DUMP_NAME`"]" `
    --timeout-seconds 600 `
    --region $REGION --output json | ConvertFrom-Json
Wait-SsmCommand $cmd.Command.CommandId $VICTIM_INSTANCE

# ------ Passo 3: Hash SHA-256 na origem ------------------------------------
Write-Host "`n==> [3/5] Calculando SHA-256 na vítima (antes de mover)..."
$cmd = aws ssm send-command --instance-ids $VICTIM_INSTANCE `
    --document-name "AWS-RunShellScript" `
    --parameters "commands=[`"sha256sum /tmp/$DUMP_NAME`"]" `
    --region $REGION --output json | ConvertFrom-Json
Wait-SsmCommand $cmd.Command.CommandId $VICTIM_INSTANCE

$hashOrigem = (aws ssm list-command-invocations --command-id $cmd.Command.CommandId `
               --details --region $REGION `
               --query "CommandInvocations[0].CommandPlugins[0].Output" --output text).Split(" ")[0].Trim()
Write-Host "  SHA-256 (origem): $hashOrigem"

# ------ Passo 4: Upload para S3 --------------------------------------------
Write-Host "`n==> [4/5] Enviando dump para S3 ($EVIDENCE_BUCKET)..."
$cmd = aws ssm send-command --instance-ids $VICTIM_INSTANCE `
    --document-name "AWS-RunShellScript" `
    --parameters "commands=[`"aws s3 cp /tmp/$DUMP_NAME s3://$EVIDENCE_BUCKET/memoria/$DUMP_NAME --region $REGION`"]" `
    --timeout-seconds 600 `
    --region $REGION --output json | ConvertFrom-Json
Wait-SsmCommand $cmd.Command.CommandId $VICTIM_INSTANCE

# ------ Passo 5: Baixar para máquina de controle e validar hash ------------
Write-Host "`n==> [5/5] Baixando e validando na máquina de controle..."
$LOCAL_PATH = "$OUTPUT_DIR\$DUMP_NAME"
aws s3 cp "s3://$EVIDENCE_BUCKET/memoria/$DUMP_NAME" $LOCAL_PATH --region $REGION

$hashLocal = (Get-FileHash $LOCAL_PATH -Algorithm SHA256).Hash.ToLower()
$size = (Get-Item $LOCAL_PATH).Length
Write-Host "  SHA-256 (destino): $hashLocal"

if ($hashLocal -eq $hashOrigem) {
    Write-Host "`n✅ INTEGRIDADE OK — hashes coincidem" -ForegroundColor Green
    Log-Custody "aquisicao-memoria" $DUMP_NAME $LOCAL_PATH $size $hashLocal
    Log-Custody "aquisicao-memoria-s3" $DUMP_NAME "s3://$EVIDENCE_BUCKET/memoria/$DUMP_NAME" $size $hashOrigem
} else {
    Write-Host "`n❌ ALERTA — hashes NÃO coincidem!" -ForegroundColor Red
    Write-Host "   Origem : $hashOrigem"
    Write-Host "   Destino: $hashLocal"
    throw "Falha de integridade na transferência"
}

Write-Host "`n==> Coleta de memória concluída."
Write-Host "   Dump local: $LOCAL_PATH"
Write-Host "   Custódia:   $CUSTODY"
