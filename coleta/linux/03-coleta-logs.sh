#!/usr/bin/env bash
# =============================================================================
# 03-coleta-logs.sh  —  Fase 3: Aquisição de Logs (Caso INC-001)
# -----------------------------------------------------------------------------
# O que faz:
#   1. Exporta findings do GuardDuty para JSON
#   2. Exporta eventos do CloudTrail (janela do incidente) para JSON
#   3. Exporta VPC Flow Logs (últimas 24h) do CloudWatch para arquivo
#   4. Faz upload de tudo para o bucket S3 de evidências
#   5. Calcula SHA-256 de cada arquivo e registra na cadeia de custódia
#
# Pré-requisitos: aws CLI + jq (sudo apt install -y jq)
#
# Autor: Professor Diego Bispo — Forense Digital em Cloud (AWS)
# =============================================================================
set -euo pipefail

# ------ VARIÁVEIS -----------------------------------------------------------
CASE_ID="INC-001"
EVIDENCE_BUCKET="lab-forense-evidencias-inc-001-XXXXXXXXXXXX"
REGION="sa-east-1"
OPERATOR="${USER}"
OUTPUT_DIR="${HOME}/forense/${CASE_ID}/logs"
FLOW_LOG_GROUP="/lab-forense/${CASE_ID}/vpc-flow-logs"

# Janela do incidente (UTC) — ajuste conforme o cenário
START_TIME=$(date -u -d "1 day ago" +"%Y-%m-%dT%H:%M:%SZ")
END_TIME=$(date -u +"%Y-%m-%dT%H:%M:%SZ")

# ------ Preparação ----------------------------------------------------------
mkdir -p "$OUTPUT_DIR"
CUSTODY="${HOME}/forense/${CASE_ID}/custody.csv"
[[ -f "$CUSTODY" ]] || echo "timestamp,fase,item,path,size_bytes,sha256,operador" > "$CUSTODY"

log_custody() {
    local fase="$1" item="$2" path="$3"
    local ts; ts=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
    local size; size=$(stat -c%s "$path")
    local hash; hash=$(sha256sum "$path" | awk '{print $1}')
    echo "$ts,$fase,$item,$path,$size,$hash,$OPERATOR" >> "$CUSTODY"
    echo "   [custódia] $item :: SHA-256 = $hash"
}

# ------ Validações ----------------------------------------------------------
echo "==> Validando credenciais AWS..."
aws sts get-caller-identity --query Account --output text >/dev/null
command -v jq >/dev/null || { echo "jq não instalado. Rode: sudo apt install -y jq"; exit 1; }

TS=$(date -u +"%Y%m%dT%H%M%SZ")

# ==========================================================================
# 1) GUARDDUTY FINDINGS
# ==========================================================================
echo ""
echo "==> [1/3] Coletando findings do GuardDuty..."
DETECTOR_ID=$(aws guardduty list-detectors --region "$REGION" \
              --query "DetectorIds[0]" --output text 2>/dev/null || echo "None")

if [[ "$DETECTOR_ID" == "None" || -z "$DETECTOR_ID" ]]; then
    echo "   ⚠ GuardDuty não está ativo nesta conta. Pulando."
else
    echo "   Detector: $DETECTOR_ID"
    FINDING_IDS=$(aws guardduty list-findings --detector-id "$DETECTOR_ID" \
                  --region "$REGION" --query "FindingIds" --output json)
    COUNT=$(echo "$FINDING_IDS" | jq 'length')
    echo "   Findings encontrados: $COUNT"

    if [[ "$COUNT" -gt 0 ]]; then
        OUT="$OUTPUT_DIR/guardduty-findings-$TS.json"
        # get-findings aceita até 50 IDs por chamada
        echo '{"Findings":[]}' > "$OUT"
        i=0
        while [[ $i -lt $COUNT ]]; do
            BATCH=$(echo "$FINDING_IDS" | jq ".[$i:$((i+50))]")
            IDS=$(echo "$BATCH" | jq -r 'join(" ")')
            RESULT=$(aws guardduty get-findings --detector-id "$DETECTOR_ID" \
                     --finding-ids $IDS --region "$REGION" --output json)
            # Junta ao arquivo acumulado
            jq --argjson new "$RESULT" '.Findings += $new.Findings' "$OUT" > "$OUT.tmp" && mv "$OUT.tmp" "$OUT"
            i=$((i+50))
        done
        log_custody "aquisicao-logs" "guardduty-findings" "$OUT"
        aws s3 cp "$OUT" "s3://$EVIDENCE_BUCKET/logs/guardduty-findings-$TS.json" --region "$REGION"
    fi
fi

# ==========================================================================
# 2) CLOUDTRAIL EVENTS
# ==========================================================================
echo ""
echo "==> [2/3] Coletando eventos do CloudTrail..."
echo "   Janela: $START_TIME → $END_TIME"

CT_OUT="$OUTPUT_DIR/cloudtrail-events-$TS.json"
RAW="$OUTPUT_DIR/cloudtrail-raw-$TS.json"

aws cloudtrail lookup-events \
    --start-time "$START_TIME" --end-time "$END_TIME" \
    --max-results 500 --region "$REGION" --output json > "$RAW"

# lookup-events retorna CloudTrailEvent como string JSON — expande cada uma
jq '{Records: [.Events[] | .CloudTrailEvent | fromjson]}' "$RAW" > "$CT_OUT"
rm -f "$RAW"

CT_COUNT=$(jq '.Records | length' "$CT_OUT")
echo "   Eventos coletados: $CT_COUNT"
log_custody "aquisicao-logs" "cloudtrail-events" "$CT_OUT"
aws s3 cp "$CT_OUT" "s3://$EVIDENCE_BUCKET/logs/cloudtrail-events-$TS.json" --region "$REGION"

# ==========================================================================
# 3) VPC FLOW LOGS
# ==========================================================================
echo ""
echo "==> [3/3] Coletando VPC Flow Logs..."

LG_EXISTS=$(aws logs describe-log-groups --log-group-name-prefix "$FLOW_LOG_GROUP" \
            --region "$REGION" --query "logGroups[0].logGroupName" --output text 2>/dev/null || echo "None")

if [[ "$LG_EXISTS" == "None" || -z "$LG_EXISTS" ]]; then
    echo "   ⚠ Log group '$FLOW_LOG_GROUP' não encontrado. VPC Flow Logs desabilitados?"
else
    echo "   Log group: $FLOW_LOG_GROUP"
    FLOW_OUT="$OUTPUT_DIR/vpc-flow-logs-$TS.txt"
    START_MS=$(($(date -d "$START_TIME" +%s) * 1000))
    END_MS=$(($(date -d "$END_TIME" +%s) * 1000))

    aws logs filter-log-events --log-group-name "$FLOW_LOG_GROUP" \
        --start-time "$START_MS" --end-time "$END_MS" \
        --region "$REGION" --output json \
        | jq -r '.events[].message' > "$FLOW_OUT"

    echo "   Registros coletados: $(wc -l < "$FLOW_OUT")"
    log_custody "aquisicao-logs" "vpc-flow-logs" "$FLOW_OUT"
    aws s3 cp "$FLOW_OUT" "s3://$EVIDENCE_BUCKET/logs/vpc-flow-logs-$TS.txt" --region "$REGION"
fi

echo ""
echo "✅ Coleta de logs concluída."
echo "   Pasta local: $OUTPUT_DIR"
echo "   S3         : s3://$EVIDENCE_BUCKET/logs/"
echo "   Custódia   : $CUSTODY"
