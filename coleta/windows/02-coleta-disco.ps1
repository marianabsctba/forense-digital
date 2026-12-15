# =============================================================================
# 02-coleta-disco.ps1  —  Fase 3: Aquisição de Disco (Caso INC-001)
# -----------------------------------------------------------------------------
# O que faz:
#   1. Descobre o volume EBS raiz da instância vítima
#   2. Cria snapshot do volume (com tags de caso e cadeia de custódia)
#   3. Aguarda o snapshot ficar 'completed'
#   4. Cria um NOVO volume a partir do snapshot (mesma AZ da forense)
#   5. Anexa o volume à estação forense como /dev/sdf (aparecerá como /dev/xvdf)
#   6. Registra IDs e hashes na cadeia de custódia
#
# PRINCÍPIO: nunca tocamos no disco da vítima — só criamos snapshot (leitura).
# O aluno vai depois MONTAR read-only na forense (parte do roteiro, não do script).
#
# Autor: Professor Diego Bispo — Forense Digital em Cloud (AWS)
# =============================================================================

# ------ VARIÁVEIS -----------------------------------------------------------
$CASE_ID           = "INC-001"
$VICTIM_INSTANCE   = "i-XXXXXXXXXXXXXXXXX"   # terraform output victim_instance_id
$FORENSIC_INSTANCE = "i-XXXXXXXXXXXXXXXXX"   # terraform output forensic_instance_id
$REGION            = "sa-east-1"
$OPERATOR          = $env:USERNAME
$OUTPUT_DIR        = "$env:USERPROFILE\forense\$CASE_ID"

# Se as variáveis acima ficarem com XXXX, o script lê os valores do
# `terraform output` do lab (não precisa copiar nada à mão).
$TERRAFORM_DIR     = Join-Path $PSScriptRoot "..\..\labs\aws\terraform"
if ($VICTIM_INSTANCE -match "XXXX" -and (Test-Path $TERRAFORM_DIR)) {
    Write-Host "==> Lendo valores do terraform output..."
    Push-Location $TERRAFORM_DIR
    try { $tf = terraform output -json | Out-String | ConvertFrom-Json } finally { Pop-Location }
    $CASE_ID           = $tf.case_id.value
    $VICTIM_INSTANCE   = $tf.victim_instance_id.value
    $FORENSIC_INSTANCE = $tf.forensic_instance_id.value
    $REGION            = $tf.region.value
    $OUTPUT_DIR        = "$env:USERPROFILE\forense\$CASE_ID"
    Write-Host "   Vítima: $VICTIM_INSTANCE | Forense: $FORENSIC_INSTANCE | Região: $REGION"
}
if ($VICTIM_INSTANCE -match "XXXX") { throw "Preencha as variáveis no topo do script (ou rode com o lab aplicado)." }

# ------ Preparação ----------------------------------------------------------
$ErrorActionPreference = "Stop"
New-Item -ItemType Directory -Force -Path $OUTPUT_DIR | Out-Null
$CUSTODY = "$OUTPUT_DIR\custody.csv"
if (-not (Test-Path $CUSTODY)) {
    "timestamp,fase,item,path,size_bytes,sha256,operador" | Out-File $CUSTODY -Encoding utf8
}
function Log-Custody($fase, $item, $refId, $size, $hash) {
    $ts = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    "$ts,$fase,$item,$refId,$size,$hash,$OPERATOR" | Out-File $CUSTODY -Append -Encoding utf8
}

# ------ Validações ----------------------------------------------------------
Write-Host "==> Validando credenciais AWS..."
aws sts get-caller-identity --query Account --output text | Out-Null
if ($LASTEXITCODE -ne 0) { throw "AWS CLI não autenticado. Rode 'aws configure'." }

# ------ Passo 1: Identificar volume raiz da vítima -------------------------
Write-Host "`n==> [1/5] Identificando volume raiz da vítima $VICTIM_INSTANCE..."
$victim = aws ec2 describe-instances --instance-ids $VICTIM_INSTANCE `
          --region $REGION --output json | ConvertFrom-Json
$rootDevice = $victim.Reservations[0].Instances[0].RootDeviceName
$rootVolume = ($victim.Reservations[0].Instances[0].BlockDeviceMappings `
               | Where-Object { $_.DeviceName -eq $rootDevice }).Ebs.VolumeId
$victimAZ = $victim.Reservations[0].Instances[0].Placement.AvailabilityZone

Write-Host "   Root device: $rootDevice"
Write-Host "   Volume ID:   $rootVolume"
Write-Host "   AZ:          $victimAZ"

# ------ Passo 2: Criar snapshot --------------------------------------------
Write-Host "`n==> [2/5] Criando snapshot do volume $rootVolume..."
$snapshot = aws ec2 create-snapshot --volume-id $rootVolume `
    --description "Forense $CASE_ID - $(Get-Date -Format 'yyyy-MM-dd HH:mm')" `
    --tag-specifications "ResourceType=snapshot,Tags=[{Key=Case,Value=$CASE_ID},{Key=Role,Value=evidence},{Key=Operator,Value=$OPERATOR}]" `
    --region $REGION --output json | ConvertFrom-Json
$SNAPSHOT_ID = $snapshot.SnapshotId
Write-Host "   Snapshot ID: $SNAPSHOT_ID"

# ------ Passo 3: Aguardar snapshot completar -------------------------------
Write-Host "`n==> [3/5] Aguardando snapshot ficar 'completed' (pode levar 3-10 min)..."
Write-Host "   " -NoNewline
do {
    Start-Sleep -Seconds 15
    $snapStatus = (aws ec2 describe-snapshots --snapshot-ids $SNAPSHOT_ID `
                   --region $REGION --query "Snapshots[0].State" --output text)
    $progress = (aws ec2 describe-snapshots --snapshot-ids $SNAPSHOT_ID `
                 --region $REGION --query "Snapshots[0].Progress" --output text)
    Write-Host "$progress " -NoNewline
} while ($snapStatus -eq "pending")
Write-Host "[$snapStatus]"
if ($snapStatus -ne "completed") { throw "Snapshot falhou: $snapStatus" }

# ------ Passo 4: Criar volume a partir do snapshot -------------------------
Write-Host "`n==> [4/5] Criando volume a partir do snapshot..."
# IMPORTANTE: o volume forense precisa estar na MESMA AZ da estação forense.
$forensic = aws ec2 describe-instances --instance-ids $FORENSIC_INSTANCE `
            --region $REGION --output json | ConvertFrom-Json
$forensicAZ = $forensic.Reservations[0].Instances[0].Placement.AvailabilityZone
Write-Host "   AZ da forense: $forensicAZ"

$newVolume = aws ec2 create-volume --snapshot-id $SNAPSHOT_ID `
    --availability-zone $forensicAZ --volume-type gp3 `
    --tag-specifications "ResourceType=volume,Tags=[{Key=Case,Value=$CASE_ID},{Key=Role,Value=evidence-copy},{Key=Operator,Value=$OPERATOR}]" `
    --region $REGION --output json | ConvertFrom-Json
$NEW_VOLUME_ID = $newVolume.VolumeId
Write-Host "   Novo volume ID: $NEW_VOLUME_ID"

Write-Host "   Aguardando volume ficar 'available'..." -NoNewline
do {
    Start-Sleep -Seconds 5
    $volStatus = (aws ec2 describe-volumes --volume-ids $NEW_VOLUME_ID `
                  --region $REGION --query "Volumes[0].State" --output text)
    Write-Host "." -NoNewline
} while ($volStatus -eq "creating")
Write-Host " [$volStatus]"

# ------ Passo 5: Anexar volume à estação forense ---------------------------
Write-Host "`n==> [5/5] Anexando volume à estação forense $FORENSIC_INSTANCE..."
aws ec2 attach-volume --volume-id $NEW_VOLUME_ID --instance-id $FORENSIC_INSTANCE `
    --device /dev/sdf --region $REGION | Out-Null

Write-Host "   Aguardando anexação..." -NoNewline
do {
    Start-Sleep -Seconds 3
    $attachState = (aws ec2 describe-volumes --volume-ids $NEW_VOLUME_ID `
                    --region $REGION --query "Volumes[0].Attachments[0].State" --output text)
    Write-Host "." -NoNewline
} while ($attachState -ne "attached")
Write-Host " [$attachState]"

# ------ Registro na cadeia de custódia -------------------------------------
Log-Custody "aquisicao-disco" "snapshot" $SNAPSHOT_ID "-" "-"
Log-Custody "aquisicao-disco" "volume-copia" $NEW_VOLUME_ID "-" "-"

Write-Host "`n✅ Coleta de disco concluída." -ForegroundColor Green
Write-Host "   Snapshot original : $SNAPSHOT_ID"
Write-Host "   Volume da cópia   : $NEW_VOLUME_ID"
Write-Host "   Anexado como      : /dev/sdf (aparece como /dev/xvdf ou /dev/nvme1n1 na forense)"
Write-Host "   Custódia          : $CUSTODY"
Write-Host "`n📋 PRÓXIMO PASSO (na estação forense, via SSM):"
Write-Host "   sudo mkdir -p /mnt/evidencia"
Write-Host "   sudo mount -o ro,noexec,nodev /dev/xvdf1 /mnt/evidencia   # read-only!"
