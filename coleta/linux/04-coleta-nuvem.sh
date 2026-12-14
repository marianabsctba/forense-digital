#!/usr/bin/env bash
# =============================================================================
# 04-coleta-nuvem.sh: Fase 3: Aquisição do plano de controle da nuvem (Caso INC-001)
# -----------------------------------------------------------------------------
# Equivalente ao windows/04-coleta-nuvem.ps1. Complementa o 03-coleta-logs,
# que exporta o Event history (sem eventos de dados e limitado a 90 dias):
#   1. Identidade de quem coleta
#   2. Arquivos ORIGINAIS do CloudTrail no S3 (com digests assinados) e o
#      resultado de `aws cloudtrail validate-logs`. Inclui os eventos de dados
#      do S3 (GetObject da exfiltração), que só existem nesses arquivos.
#   3. IAM: relatório de credenciais, autorizações e chaves do usuário suspeito
#   4. EC2 e rede: instâncias, security groups, volumes, snapshots, Flow Logs
#   5. Bucket de evidências: versões, Object Lock e criptografia
# Cada arquivo entra no custody.csv com SHA-256, e o lote sobe para
# s3://<bucket>/nuvem/<timestamp>/ com um MANIFESTO.sha256.
#
# Se as variáveis ficarem com XXXX, o script tenta lê-las do `terraform output`.
# Pré-requisitos: aws CLI + jq (sudo apt install -y jq)
# =============================================================================
set -euo pipefail

# ------ VARIÁVEIS -----------------------------------------------------------
CASE_ID="INC-001"
EVIDENCE_BUCKET="lab-forense-evidencias-inc-001-XXXXXXXXXXXX"
TRAIL_BUCKET="lab-forense-cloudtrail-inc-001-XXXXXXXXXXXX"
TRAIL_ARN="arn:aws:cloudtrail:sa-east-1:XXXXXXXXXXXX:trail/lab-forense-INC-001"
VPC_ID="vpc-XXXXXXXXXXXXXXXXX"
SUSPECT_USER="svc-backup-prod"
REGION="sa-east-1"
OPERATOR="${USER:-perito}"
TERRAFORM_DIR="$(cd "$(dirname "$0")" && pwd)/../../labs/aws/terraform"

# Janela do incidente (UTC): ajuste conforme o cenário
START_TIME=$(date -u -d "1 day ago" +"%Y-%m-%dT%H:%M:%SZ")

# ------ Preparação ----------------------------------------------------------
command -v jq >/dev/null || { echo "jq não instalado. Rode: sudo apt install -y jq"; exit 1; }

if [[ "$EVIDENCE_BUCKET" == *XXXX* && -d "$TERRAFORM_DIR" ]]; then
    echo "==> Lendo valores do terraform output..."
    TF=$(cd "$TERRAFORM_DIR" && terraform output -json)
    CASE_ID=$(jq -r .case_id.value <<<"$TF")
    EVIDENCE_BUCKET=$(jq -r .evidence_bucket.value <<<"$TF")
    TRAIL_BUCKET=$(jq -r .cloudtrail_bucket.value <<<"$TF")
    TRAIL_ARN=$(jq -r .cloudtrail_arn.value <<<"$TF")
    VPC_ID=$(jq -r .vpc_id.value <<<"$TF")
    REGION=$(jq -r .region.value <<<"$TF")
fi
[[ "$EVIDENCE_BUCKET" == *XXXX* ]] && { echo "Preencha as variáveis no topo do script."; exit 1; }

TS=$(date -u +"%Y%m%dT%H%M%SZ")
OUTPUT_DIR="${HOME}/forense/${CASE_ID}/nuvem/${TS}"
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

# Roda o AWS CLI e grava a saída num arquivo. Falha de um item não derruba a coleta.
save_aws() {
    local arquivo="$1"; shift
    local destino="$OUTPUT_DIR/$arquivo"
    if aws "$@" --region "$REGION" --output json > "$destino" 2> "$destino.err"; then
        rm -f "$destino.err"
        log_custody "aquisicao-nuvem" "$arquivo" "$destino"
    else
        echo "   ⚠ $arquivo não coletado: $(cat "$destino.err")"
        rm -f "$destino" "$destino.err"
    fi
}

echo "==> Validando credenciais AWS..."
aws sts get-caller-identity --query Account --output text >/dev/null

# ==========================================================================
# 1) IDENTIDADE DO COLETOR
# ==========================================================================
echo; echo "==> [1/5] Identidade de quem coleta"
save_aws "coletor-identidade.json" sts get-caller-identity

# ==========================================================================
# 2) CLOUDTRAIL: ARQUIVOS ORIGINAIS + VALIDAÇÃO DE INTEGRIDADE
# ==========================================================================
echo; echo "==> [2/5] Arquivos originais do CloudTrail"
if [[ "$TRAIL_BUCKET" == desativado* ]]; then
    echo "   ⚠ Trail do lab desativado. Pulando."
else
    CT_DIR="$OUTPUT_DIR/cloudtrail-original"
    aws s3 sync "s3://$TRAIL_BUCKET/AWSLogs/" "$CT_DIR" --region "$REGION" --only-show-errors
    N=$(find "$CT_DIR" -type f 2>/dev/null | wc -l)
    echo "   Arquivos baixados: $N (logs .json.gz e digests)"
    while IFS= read -r -d '' f; do
        log_custody "aquisicao-nuvem" "cloudtrail/$(basename "$f")" "$f"
    done < <(find "$CT_DIR" -type f -print0 2>/dev/null)

    # Digests saem de hora em hora: em um lab recém-criado pode não haver nenhum ainda.
    echo "   Validando integridade (validate-logs)..."
    VAL_OUT="$OUTPUT_DIR/cloudtrail-validate-logs.txt"
    aws cloudtrail validate-logs --trail-arn "$TRAIL_ARN" --region "$REGION" \
        --start-time "$START_TIME" --verbose > "$VAL_OUT" 2>&1 || true
    tail -n 6 "$VAL_OUT" | sed 's/^/   /'
    log_custody "aquisicao-nuvem" "cloudtrail-validate-logs" "$VAL_OUT"
fi

# ==========================================================================
# 3) IAM
# ==========================================================================
echo; echo "==> [3/5] Estado do IAM"
for _ in $(seq 1 10); do
    [[ "$(aws iam generate-credential-report --query State --output text)" == "COMPLETE" ]] && break
    sleep 3
done
CR_OUT="$OUTPUT_DIR/iam-credential-report.csv"
aws iam get-credential-report --query Content --output text | base64 -d > "$CR_OUT"
log_custody "aquisicao-nuvem" "iam-credential-report.csv" "$CR_OUT"

save_aws "iam-account-authorization-details.json" iam get-account-authorization-details
save_aws "iam-${SUSPECT_USER}-access-keys.json"    iam list-access-keys --user-name "$SUSPECT_USER"

for k in $(aws iam list-access-keys --user-name "$SUSPECT_USER" \
             --query "AccessKeyMetadata[].AccessKeyId" --output text 2>/dev/null || true); do
    [[ "$k" == AKIA* ]] && save_aws "iam-access-key-last-used-$k.json" iam get-access-key-last-used --access-key-id "$k"
done

# ==========================================================================
# 4) EC2 E REDE
# ==========================================================================
echo; echo "==> [4/5] Estado de EC2 e rede"
save_aws "ec2-instances.json"        ec2 describe-instances --filters "Name=tag:Case,Values=$CASE_ID"
save_aws "ec2-security-groups.json"  ec2 describe-security-groups --filters "Name=vpc-id,Values=$VPC_ID"
save_aws "ec2-volumes.json"          ec2 describe-volumes --filters "Name=tag:Case,Values=$CASE_ID"
save_aws "ec2-snapshots.json"        ec2 describe-snapshots --owner-ids self --filters "Name=tag:Case,Values=$CASE_ID"
save_aws "ec2-flow-logs-config.json" ec2 describe-flow-logs --filter "Name=resource-id,Values=$VPC_ID"

# ==========================================================================
# 5) BUCKET DE EVIDÊNCIAS
# ==========================================================================
echo; echo "==> [5/5] Estado do bucket de evidências"
save_aws "s3-evidencias-versoes.json"      s3api list-object-versions --bucket "$EVIDENCE_BUCKET"
save_aws "s3-evidencias-object-lock.json"  s3api get-object-lock-configuration --bucket "$EVIDENCE_BUCKET"
save_aws "s3-evidencias-criptografia.json" s3api get-bucket-encryption --bucket "$EVIDENCE_BUCKET"

# ==========================================================================
# MANIFESTO E ENVIO
# ==========================================================================
echo; echo "==> Gerando manifesto e enviando ao bucket de evidências"
( cd "$OUTPUT_DIR" && find . -type f ! -name MANIFESTO.sha256 -print0 | sort -z \
    | xargs -0 sha256sum | sed 's#  \./#  #' > MANIFESTO.sha256 )
log_custody "aquisicao-nuvem" "MANIFESTO.sha256" "$OUTPUT_DIR/MANIFESTO.sha256"

aws s3 cp "$OUTPUT_DIR" "s3://$EVIDENCE_BUCKET/nuvem/$TS/" --recursive --region "$REGION" --only-show-errors

echo
echo "✅ Coleta do plano de controle concluída."
echo "   Pasta local: $OUTPUT_DIR"
echo "   S3         : s3://$EVIDENCE_BUCKET/nuvem/$TS/ (imutável pelo Object Lock)"
echo "   Custódia   : $CUSTODY"
echo "   Conferência: cd $OUTPUT_DIR && sha256sum -c MANIFESTO.sha256"
