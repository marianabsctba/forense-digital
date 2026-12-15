#!/usr/bin/env bash
# =============================================================================
# 01-coleta-memoria.sh  —  Fase 3: Aquisição de Memória (Caso INC-001)
# -----------------------------------------------------------------------------
# O que faz:
#   1. Instala/baixa AVML na vítima via SSM Session Manager
#   2. Executa AVML para gerar dump de memória em /tmp/memoria.lime
#   3. Calcula SHA-256 do dump NA vítima (antes de mover)
#   4. Envia o dump para o bucket S3 de evidências
#   5. Baixa o dump para a máquina de controle e valida o hash
#   6. Registra tudo em custody.csv (cadeia de custódia)
#
# Pré-requisitos:
#   - AWS CLI configurado (aws sts get-caller-identity funcionando)
#   - jq instalado (sudo apt install -y jq)
#   - Instância vítima RODANDO e com agente SSM ativo
#
# Autor: Professor Diego Bispo — Forense Digital em Cloud (AWS)
# =============================================================================
set -euo pipefail

# ------ VARIÁVEIS — preencha com os outputs do terraform apply ---------------
CASE_ID="INC-001"
VICTIM_INSTANCE="i-XXXXXXXXXXXXXXXXX"        # terraform output victim_instance_id
EVIDENCE_BUCKET="lab-forense-evidencias-inc-001-XXXXXXXXXXXX"
REGION="sa-east-1"
OPERATOR="${USER}"
OUTPUT_DIR="${HOME}/forense/${CASE_ID}"

# ------ Preparação ----------------------------------------------------------
mkdir -p "$OUTPUT_DIR"
CUSTODY="$OUTPUT_DIR/custody.csv"
[[ -f "$CUSTODY" ]] || echo "timestamp,fase,item,path,size_bytes,sha256,operador" > "$CUSTODY"

log_custody() {
    local fase="$1" item="$2" path="$3" size="$4" hash="$5"
    local ts; ts=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
    echo "$ts,$fase,$item,$path,$size,$hash,$OPERATOR" >> "$CUSTODY"
}

wait_ssm() {
    local cmd_id="$1"
    printf "  Aguardando SSM %s ..." "$cmd_id"
    local status
    while true; do
        sleep 3
        status=$(aws ssm list-command-invocations --command-id "$cmd_id" --details \
                 --region "$REGION" --query "CommandInvocations[0].Status" --output text)
        printf "."
        [[ "$status" != "Pending" && "$status" != "InProgress" ]] && break
    done
    echo " [$status]"
    if [[ "$status" != "Success" ]]; then
        aws ssm list-command-invocations --command-id "$cmd_id" --details \
            --region "$REGION" \
            --query "CommandInvocations[0].CommandPlugins[0].Output" --output text
        echo "ERRO: comando SSM falhou ($status)"; exit 1
    fi
}

# ------ Validações ----------------------------------------------------------
echo "==> Validando credenciais AWS..."
aws sts get-caller-identity --query Account --output text >/dev/null

echo "==> Verificando instância $VICTIM_INSTANCE..."
STATE=$(aws ec2 describe-instances --instance-ids "$VICTIM_INSTANCE" \
        --region "$REGION" --query "Reservations[0].Instances[0].State.Name" --output text)
[[ "$STATE" == "running" ]] || { echo "Instância não está rodando: $STATE"; exit 1; }

echo "==> Verificando registro SSM..."
PING=$(aws ssm describe-instance-information \
       --filters "Key=InstanceIds,Values=$VICTIM_INSTANCE" \
       --region "$REGION" --query "InstanceInformationList[0].PingStatus" --output text)
[[ "$PING" == "Online" ]] || { echo "Agente SSM não está online: $PING"; exit 1; }

TS=$(date -u +"%Y%m%dT%H%M%SZ")
DUMP_NAME="memoria-${CASE_ID}-${TS}.lime"

# ------ Passo 1: Instalar AVML na vítima -----------------------------------
echo ""
echo "==> [1/5] Instalando AVML na vítima..."
CMD_ID=$(aws ssm send-command --instance-ids "$VICTIM_INSTANCE" \
    --document-name "AWS-RunShellScript" \
    --comment "Instalar AVML - Caso $CASE_ID" \
    --parameters 'commands=["curl -fsSL -o /tmp/avml https://github.com/microsoft/avml/releases/download/v0.21.0/avml","chmod +x /tmp/avml","/tmp/avml --version"]' \
    --region "$REGION" --query "Command.CommandId" --output text)
wait_ssm "$CMD_ID"

# ------ Passo 2: Executar AVML ---------------------------------------------
echo ""
echo "==> [2/5] Capturando memória (pode levar 1-3 min)..."
CMD_ID=$(aws ssm send-command --instance-ids "$VICTIM_INSTANCE" \
    --document-name "AWS-RunShellScript" \
    --comment "Dump memoria AVML - Caso $CASE_ID" \
    --parameters "commands=[\"/tmp/avml acquire /tmp/$DUMP_NAME\",\"ls -lh /tmp/$DUMP_NAME\"]" \
    --timeout-seconds 600 \
    --region "$REGION" --query "Command.CommandId" --output text)
wait_ssm "$CMD_ID"

# ------ Passo 3: Hash SHA-256 na origem ------------------------------------
echo ""
echo "==> [3/5] Calculando SHA-256 na vítima..."
CMD_ID=$(aws ssm send-command --instance-ids "$VICTIM_INSTANCE" \
    --document-name "AWS-RunShellScript" \
    --parameters "commands=[\"sha256sum /tmp/$DUMP_NAME\"]" \
    --region "$REGION" --query "Command.CommandId" --output text)
wait_ssm "$CMD_ID"

HASH_ORIGEM=$(aws ssm list-command-invocations --command-id "$CMD_ID" --details \
              --region "$REGION" \
              --query "CommandInvocations[0].CommandPlugins[0].Output" --output text \
              | awk '{print $1}')
echo "  SHA-256 (origem): $HASH_ORIGEM"

# ------ Passo 4: Upload para S3 --------------------------------------------
echo ""
echo "==> [4/5] Enviando dump para S3 ($EVIDENCE_BUCKET)..."
CMD_ID=$(aws ssm send-command --instance-ids "$VICTIM_INSTANCE" \
    --document-name "AWS-RunShellScript" \
    --parameters "commands=[\"aws s3 cp /tmp/$DUMP_NAME s3://$EVIDENCE_BUCKET/memoria/$DUMP_NAME --region $REGION\"]" \
    --timeout-seconds 600 \
    --region "$REGION" --query "Command.CommandId" --output text)
wait_ssm "$CMD_ID"

# ------ Passo 5: Baixar e validar ------------------------------------------
echo ""
echo "==> [5/5] Baixando e validando na máquina de controle..."
LOCAL_PATH="$OUTPUT_DIR/$DUMP_NAME"
aws s3 cp "s3://$EVIDENCE_BUCKET/memoria/$DUMP_NAME" "$LOCAL_PATH" --region "$REGION"

HASH_LOCAL=$(sha256sum "$LOCAL_PATH" | awk '{print $1}')
SIZE=$(stat -c%s "$LOCAL_PATH")
echo "  SHA-256 (destino): $HASH_LOCAL"

if [[ "$HASH_LOCAL" == "$HASH_ORIGEM" ]]; then
    echo ""
    echo "✅ INTEGRIDADE OK — hashes coincidem"
    log_custody "aquisicao-memoria" "$DUMP_NAME" "$LOCAL_PATH" "$SIZE" "$HASH_LOCAL"
    log_custody "aquisicao-memoria-s3" "$DUMP_NAME" "s3://$EVIDENCE_BUCKET/memoria/$DUMP_NAME" "$SIZE" "$HASH_ORIGEM"
else
    echo ""
    echo "❌ ALERTA — hashes NÃO coincidem!"
    echo "   Origem : $HASH_ORIGEM"
    echo "   Destino: $HASH_LOCAL"
    exit 1
fi

echo ""
echo "==> Coleta de memória concluída."
echo "   Dump local: $LOCAL_PATH"
echo "   Custódia:   $CUSTODY"
