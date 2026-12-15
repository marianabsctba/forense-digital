# =============================================================================
# destruir-lab.ps1: limpeza completa do laboratório ao final da aula
# -----------------------------------------------------------------------------
# Por que existe: a vítima sobe com proteção contra terminação, e um
# `terraform destroy` direto falha com OperationNotPermitted se nenhum aluno
# tiver desligado essa proteção. Além disso, snapshots e volumes criados pelos
# alunos na Fase 3 não pertencem ao Terraform e ficariam cobrando.
#
# O que faz:
#   1. Desliga a proteção contra terminação das vítimas (Linux e Windows) e
#      apaga as chaves de acesso que o simular-ataque.ps1 criou para o
#      svc-backup-prod (sem isso o IAM recusa apagar o usuário)
#   2. Roda `terraform destroy` (pede o "yes" de sempre)
#   3. Lista snapshots e volumes com a tag Case do caso e, com confirmação,
#      apaga (são os criados pelos alunos com a tag do roteiro)
#
# Uso:
#   .\destruir-lab.ps1                      # usa o terraform.tfvars
#   .\destruir-lab.ps1 -var "lab_cidr=..."  # argumentos extras vão para o destroy
#
# Funciona no Windows PowerShell 5.1 e no PowerShell 7.
# =============================================================================
param(
    [string]$TerraformDir = (Join-Path $PSScriptRoot "..\terraform"),
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$TerraformArgs
)

$ErrorActionPreference = "Stop"

Push-Location $TerraformDir
try {
    $tf = terraform output -json | Out-String | ConvertFrom-Json
    $REGION = $tf.region.value
    $CASE_ID = $tf.case_id.value
    if (-not $REGION -or -not $CASE_ID) { throw "Saídas do Terraform não encontradas. O lab está aplicado nesta pasta?" }
    $vitimas = @($tf.victim_instance_id.value, $tf.victim_windows_instance_id.value) | Where-Object { $_ -like "i-*" }

    # ------ 1) Proteção contra terminação -----------------------------------
    Write-Host "`n==> [1/3] Desligando proteção das vítimas e apagando chaves do atacante" -ForegroundColor Cyan
    foreach ($id in $vitimas) {
        aws ec2 modify-instance-attribute --region $REGION --instance-id $id --no-disable-api-termination
        if ($LASTEXITCODE -ne 0) { throw "Não consegui desligar a proteção de $id." }
        Write-Host "   $id liberada"
    }

    # As chaves do svc-backup-prod não pertencem ao Terraform. Sem apagá-las, o
    # DeleteUser falha com DeleteConflict. (O force_destroy faria isso, mas também
    # chama iam:DeleteLoginProfile, que o plano gratuito da AWS bloqueia.)
    $usuario = "svc-backup-prod"
    # Se o usuário já não existir, o list-access-keys falha: isso não é erro aqui.
    $ErrorActionPreference = "Continue"
    $chaves = aws iam list-access-keys --user-name $usuario --query "AccessKeyMetadata[].AccessKeyId" --output text 2>&1 |
        Where-Object { $_ -is [string] }
    $ErrorActionPreference = "Stop"
    foreach ($k in (($chaves -split "\s+") | Where-Object { $_ -like "AKIA*" })) {
        aws iam delete-access-key --user-name $usuario --access-key-id $k
        if ($LASTEXITCODE -ne 0) { throw "Não consegui apagar a chave $k do $usuario." }
        Write-Host "   chave $k do $usuario apagada"
    }

    # ------ 2) Terraform destroy --------------------------------------------
    Write-Host "`n==> [2/3] terraform destroy" -ForegroundColor Cyan
    if ($TerraformArgs) { terraform destroy -var "victim_termination_protection=false" @TerraformArgs }
    else { terraform destroy -var "victim_termination_protection=false" }
    if ($LASTEXITCODE -ne 0) {
        throw "terraform destroy falhou. Se o erro for no bucket de evidências (Object Lock), veja a seção de limpeza do README."
    }
}
finally { Pop-Location }

# ------ 3) Sobras criadas pelos alunos -----------------------------------------
Write-Host "`n==> [3/3] Procurando snapshots e volumes com a tag Case=$CASE_ID" -ForegroundColor Cyan
$snaps = aws ec2 describe-snapshots --region $REGION --owner-ids self `
    --filters "Name=tag:Case,Values=$CASE_ID" --query "Snapshots[].SnapshotId" --output text
$vols = aws ec2 describe-volumes --region $REGION `
    --filters "Name=tag:Case,Values=$CASE_ID" "Name=status,Values=available" --query "Volumes[].VolumeId" --output text

$snaps = @(($snaps -split "\s+") | Where-Object { $_ -like "snap-*" })
$vols  = @(($vols  -split "\s+") | Where-Object { $_ -like "vol-*" })

if ($snaps.Count -eq 0 -and $vols.Count -eq 0) {
    Write-Host "   Nada sobrando com essa tag."
} else {
    Write-Host "   Snapshots: $($snaps -join ', ')"
    Write-Host "   Volumes  : $($vols -join ', ')"
    $resp = Read-Host "   Apagar DEFINITIVAMENTE estes itens? Não há como desfazer. (s/N)"
    if ($resp -match "^[sS]") {
        foreach ($v in $vols)  { aws ec2 delete-volume   --region $REGION --volume-id $v;   Write-Host "   apagado $v" }
        foreach ($s in $snaps) { aws ec2 delete-snapshot --region $REGION --snapshot-id $s; Write-Host "   apagado $s" }
    } else {
        Write-Host "   Mantidos. Apague depois pelo console (EC2 > Snapshots / Volumes)."
    }
}

Write-Host "`nLimpeza concluída." -ForegroundColor Green
Write-Host "   A chave KMS das evidências fica agendada para exclusão em 7 dias (regra da AWS)."
Write-Host "   Snapshots sem a tag Case não foram tocados: confira no console."
