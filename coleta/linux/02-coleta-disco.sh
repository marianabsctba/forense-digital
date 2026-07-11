#!/usr/bin/env bash
# =============================================================================
# 02-coleta-disco.sh  —  Fase 3: Aquisição de Disco (Caso INC-001)
# -----------------------------------------------------------------------------
# O que faz:
#   1. Descobre o volume EBS raiz da instância vítima
#   2. Cria snapshot do volume (com tags de caso)
#   3. Aguarda o snapshot ficar 'completed'
#   4. Cria um NOVO volume a partir do snapshot (mesma AZ da forense)
#   5. Anexa o volume à estação forense como /dev/sdf
#   6. Registra IDs na cadeia de custódia
#
# PRINCÍPIO: nunca tocamos no disco da vítima — só snapshot (leitura).
# O aluno depois monta read-only na forense (parte do roteiro).
#
# Autor: Professor Diego Bispo — Forense Digital em Cloud (AWS)
# =============================================================================
set -euo pipefail

# ------ VARIÁVEIS -----------------------------------------------------------
CASE_ID="INC-001"
VICTIM_INSTANCE="i-XXXXXXXXXXXXXXXXX"       # terraform output victim_instance_id
FORENSIC_INSTANCE="i-XXXXXXXXXXXXXXXXX"     # terraform output forensic_instance_id
REGION="sa-east-1"
OPERATOR="${USER}"
OUTPUT_DIR="${HOME}/forense/${CASE_ID}"

# ------ Preparação ----------------------------------------------------------
mkdir -p "$OUTPUT_DIR"
CUSTODY="$OUTPUT_DIR/custody.csv"
[[ -f "$CUSTODY" ]] || echo "timestamp,fase,item,path,size_bytes,sha256,operador" > "$CUSTODY"

log_custody() {
    local ts; ts=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
    echo "$ts,$1,$2,$3,$4,$5,$OPERATOR" >> "$CUSTODY"
}

# ------ Validações ----------------------------------------------------------
echo "==> Validando credenciais AWS..."
aws sts get-caller-identity --query Account --output text >/dev/null

# ------ Passo 1: Identificar volume raiz da vítima -------------------------
echo ""
echo "==> [1/5] Identificando volume raiz da vítima $VICTIM_INSTANCE..."
ROOT_DEVICE=$(aws ec2 describe-instances --instance-ids "$VICTIM_INSTANCE" \
              --region "$REGION" \
              --query "Reservations[0].Instances[0].RootDeviceName" --output text)
ROOT_VOLUME=$(aws ec2 describe-instances --instance-ids "$VICTIM_INSTANCE" \
              --region "$REGION" \
              --query "Reservations[0].Instances[0].BlockDeviceMappings[?DeviceName=='$ROOT_DEVICE'].Ebs.VolumeId" \
              --output text)
VICTIM_AZ=$(aws ec2 describe-instances --instance-ids "$VICTIM_INSTANCE" \
            --region "$REGION" \
            --query "Reservations[0].Instances[0].Placement.AvailabilityZone" --output text)

echo "   Root device: $ROOT_DEVICE"
echo "   Volume ID:   $ROOT_VOLUME"
echo "   AZ:          $VICTIM_AZ"

# ------ Passo 2: Criar snapshot --------------------------------------------
echo ""
echo "==> [2/5] Criando snapshot do volume $ROOT_VOLUME..."
SNAPSHOT_ID=$(aws ec2 create-snapshot --volume-id "$ROOT_VOLUME" \
    --description "Forense $CASE_ID - $(date -u +'%Y-%m-%d %H:%M')" \
    --tag-specifications "ResourceType=snapshot,Tags=[{Key=Case,Value=$CASE_ID},{Key=Role,Value=evidence},{Key=Operator,Value=$OPERATOR}]" \
    --region "$REGION" --query "SnapshotId" --output text)
echo "   Snapshot ID: $SNAPSHOT_ID"

# ------ Passo 3: Aguardar snapshot completar -------------------------------
echo ""
echo "==> [3/5] Aguardando snapshot ficar 'completed' (pode levar 3-10 min)..."
printf "   "
while true; do
    sleep 15
    SNAP_STATUS=$(aws ec2 describe-snapshots --snapshot-ids "$SNAPSHOT_ID" \
                  --region "$REGION" --query "Snapshots[0].State" --output text)
    PROGRESS=$(aws ec2 describe-snapshots --snapshot-ids "$SNAPSHOT_ID" \
               --region "$REGION" --query "Snapshots[0].Progress" --output text)
    printf "%s " "$PROGRESS"
    [[ "$SNAP_STATUS" != "pending" ]] && break
done
echo "[$SNAP_STATUS]"
[[ "$SNAP_STATUS" == "completed" ]] || { echo "Snapshot falhou: $SNAP_STATUS"; exit 1; }

# ------ Passo 4: Criar volume a partir do snapshot -------------------------
echo ""
echo "==> [4/5] Criando volume a partir do snapshot..."
FORENSIC_AZ=$(aws ec2 describe-instances --instance-ids "$FORENSIC_INSTANCE" \
              --region "$REGION" \
              --query "Reservations[0].Instances[0].Placement.AvailabilityZone" --output text)
echo "   AZ da forense: $FORENSIC_AZ"

NEW_VOLUME_ID=$(aws ec2 create-volume --snapshot-id "$SNAPSHOT_ID" \
    --availability-zone "$FORENSIC_AZ" --volume-type gp3 \
    --tag-specifications "ResourceType=volume,Tags=[{Key=Case,Value=$CASE_ID},{Key=Role,Value=evidence-copy},{Key=Operator,Value=$OPERATOR}]" \
    --region "$REGION" --query "VolumeId" --output text)
echo "   Novo volume ID: $NEW_VOLUME_ID"

printf "   Aguardando volume ficar 'available'..."
while true; do
    sleep 5
    VOL_STATUS=$(aws ec2 describe-volumes --volume-ids "$NEW_VOLUME_ID" \
                 --region "$REGION" --query "Volumes[0].State" --output text)
    printf "."
    [[ "$VOL_STATUS" != "creating" ]] && break
done
echo " [$VOL_STATUS]"

# ------ Passo 5: Anexar volume à estação forense ---------------------------
echo ""
echo "==> [5/5] Anexando volume à estação forense $FORENSIC_INSTANCE..."
aws ec2 attach-volume --volume-id "$NEW_VOLUME_ID" \
    --instance-id "$FORENSIC_INSTANCE" \
    --device /dev/sdf --region "$REGION" >/dev/null

printf "   Aguardando anexação..."
while true; do
    sleep 3
    ATTACH_STATE=$(aws ec2 describe-volumes --volume-ids "$NEW_VOLUME_ID" \
                   --region "$REGION" \
                   --query "Volumes[0].Attachments[0].State" --output text)
    printf "."
    [[ "$ATTACH_STATE" == "attached" ]] && break
done
echo " [$ATTACH_STATE]"

# ------ Registro na cadeia de custódia -------------------------------------
log_custody "aquisicao-disco" "snapshot" "$SNAPSHOT_ID" "-" "-"
log_custody "aquisicao-disco" "volume-copia" "$NEW_VOLUME_ID" "-" "-"

echo ""
echo "✅ Coleta de disco concluída."
echo "   Snapshot original : $SNAPSHOT_ID"
echo "   Volume da cópia   : $NEW_VOLUME_ID"
echo "   Anexado como      : /dev/sdf (aparece como /dev/xvdf ou /dev/nvme1n1 na forense)"
echo "   Custódia          : $CUSTODY"
echo ""
echo "📋 PRÓXIMO PASSO (na estação forense, via SSM):"
echo "   sudo mkdir -p /mnt/evidencia"
echo "   sudo mount -o ro,noexec,nodev /dev/xvdf1 /mnt/evidencia   # read-only!"
