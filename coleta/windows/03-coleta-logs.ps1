# =============================================================================
# 03-coleta-logs.ps1  —  Fase 3: Aquisição de Logs (Caso INC-001)
# -----------------------------------------------------------------------------
# O que faz:
#   1. Exporta findings do GuardDuty (últimos 30 dias) para JSON
#   2. Exporta eventos do CloudTrail (janela do incidente) para JSON
#   3. Exporta VPC Flow Logs (últimas 24h) do CloudWatch para arquivo
#   4. Faz upload de tudo para o bucket S3 de evidências
#   5. Calcula SHA-256 de cada arquivo e registra na cadeia de custódia
#
# Autor: Professor Diego Bispo — Forense Digital em Cloud (AWS)
# =============================================================================

# ------ VARIÁVEIS -----------------------------------------------------------
$CASE_ID          = "INC-001"
$EVIDENCE_BUCKET  = "lab-forense-evidencias-inc-001-XXXXXXXXXXXX"
$REGION           = "sa-east-1"
$OPERATOR         = $env:USERNAME
$OUTPUT_DIR       = "$env:USERPROFILE\forense\$CASE_ID\logs"
$FLOW_LOG_GROUP   = "/lab-forense/$CASE_ID/vpc-flow-logs"

# Janela do incidente (UTC) — ajuste conforme o cenário
$START_TIME       = (Get-Date).ToUniversalTime().AddDays(-1)
$END_TIME         = (Get-Date).ToUniversalTime()

# ------ Preparação ----------------------------------------------------------
$ErrorActionPreference = "Stop"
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

# ------ Validações ----------------------------------------------------------
Write-Host "==> Validando credenciais AWS..."
aws sts get-caller-identity --query Account --output text | Out-Null
if ($LASTEXITCODE -ne 0) { throw "AWS CLI não autenticado." }

$TS = (Get-Date).ToUniversalTime().ToString("yyyyMMddTHHmmssZ")

# ==========================================================================
# 1) GUARDDUTY FINDINGS
# ==========================================================================
Write-Host "`n==> [1/3] Coletando findings do GuardDuty..."
$detectorId = (aws guardduty list-detectors --region $REGION `
               --query "DetectorIds[0]" --output text)

if ($detectorId -eq "None" -or [string]::IsNullOrEmpty($detectorId)) {
    Write-Host "   ⚠ GuardDuty não está ativo nesta conta. Pulando." -ForegroundColor Yellow
} else {
    Write-Host "   Detector: $detectorId"
    $findingIds = (aws guardduty list-findings --detector-id $detectorId `
                   --region $REGION --query "FindingIds" --output json | ConvertFrom-Json)
    Write-Host "   Findings encontrados: $($findingIds.Count)"

    if ($findingIds.Count -gt 0) {
        $out = "$OUTPUT_DIR\guardduty-findings-$TS.json"
        # get-findings aceita até 50 IDs por chamada
        $all = @()
        for ($i = 0; $i -lt $findingIds.Count; $i += 50) {
            $batch = $findingIds[$i..([Math]::Min($i+49, $findingIds.Count-1))]
            $result = aws guardduty get-findings --detector-id $detectorId `
                      --finding-ids ($batch -join " ") --region $REGION --output json | ConvertFrom-Json
            $all += $result.Findings
        }
        @{ Findings = $all } | ConvertTo-Json -Depth 20 | Out-File $out -Encoding utf8
        Log-Custody "aquisicao-logs" "guardduty-findings" $out
        aws s3 cp $out "s3://$EVIDENCE_BUCKET/logs/guardduty-findings-$TS.json" --region $REGION
    }
}

# ==========================================================================
# 2) CLOUDTRAIL EVENTS
# ==========================================================================
Write-Host "`n==> [2/3] Coletando eventos do CloudTrail..."
Write-Host "   Janela: $($START_TIME.ToString('yyyy-MM-dd HH:mm')) UTC → $($END_TIME.ToString('yyyy-MM-dd HH:mm')) UTC"

$startEpoch = [int][double]::Parse((Get-Date $START_TIME -UFormat %s))
$endEpoch   = [int][double]::Parse((Get-Date $END_TIME -UFormat %s))

$ctOut = "$OUTPUT_DIR\cloudtrail-events-$TS.json"
$events = aws cloudtrail lookup-events `
    --start-time $START_TIME.ToString("yyyy-MM-ddTHH:mm:ssZ") `
    --end-time $END_TIME.ToString("yyyy-MM-ddTHH:mm:ssZ") `
    --max-results 500 --region $REGION --output json | ConvertFrom-Json

# lookup-events retorna CloudTrailEvent como string JSON — expande cada uma
$eventos = @()
foreach ($e in $events.Events) {
    try { $eventos += ($e.CloudTrailEvent | ConvertFrom-Json) }
    catch { $eventos += $e }
}
@{ Records = $eventos } | ConvertTo-Json -Depth 20 | Out-File $ctOut -Encoding utf8
Write-Host "   Eventos coletados: $($eventos.Count)"
Log-Custody "aquisicao-logs" "cloudtrail-events" $ctOut
aws s3 cp $ctOut "s3://$EVIDENCE_BUCKET/logs/cloudtrail-events-$TS.json" --region $REGION

# ==========================================================================
# 3) VPC FLOW LOGS
# ==========================================================================
Write-Host "`n==> [3/3] Coletando VPC Flow Logs..."

# Verifica se o log group existe
$lgExists = (aws logs describe-log-groups --log-group-name-prefix $FLOW_LOG_GROUP `
             --region $REGION --query "logGroups[0].logGroupName" --output text)

if ($lgExists -eq "None" -or [string]::IsNullOrEmpty($lgExists)) {
    Write-Host "   ⚠ Log group '$FLOW_LOG_GROUP' não encontrado. VPC Flow Logs desabilitados?" -ForegroundColor Yellow
} else {
    Write-Host "   Log group: $FLOW_LOG_GROUP"
    $flowOut = "$OUTPUT_DIR\vpc-flow-logs-$TS.txt"
    $startMs = $startEpoch * 1000
    $endMs   = $endEpoch * 1000

    # filter-log-events retorna paginado; usamos --output text para linha por linha
    aws logs filter-log-events --log-group-name $FLOW_LOG_GROUP `
        --start-time $startMs --end-time $endMs `
        --region $REGION --output json > "$flowOut.raw.json"

    # Extrai só os campos 'message' para arquivo texto (fica mais legível)
    $raw = Get-Content "$flowOut.raw.json" -Raw | ConvertFrom-Json
    $raw.events | ForEach-Object { $_.message } | Out-File $flowOut -Encoding utf8
    Remove-Item "$flowOut.raw.json"

    Write-Host "   Registros coletados: $((Get-Content $flowOut).Count)"
    Log-Custody "aquisicao-logs" "vpc-flow-logs" $flowOut
    aws s3 cp $flowOut "s3://$EVIDENCE_BUCKET/logs/vpc-flow-logs-$TS.txt" --region $REGION
}

Write-Host "`n✅ Coleta de logs concluída." -ForegroundColor Green
Write-Host "   Pasta local: $OUTPUT_DIR"
Write-Host "   S3         : s3://$EVIDENCE_BUCKET/logs/"
Write-Host "   Custódia   : $CUSTODY"
