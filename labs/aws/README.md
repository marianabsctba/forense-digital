# Kit de Laboratório — Forense Digital em Nuvem (AWS)

Provisiona o cenário de "comprometimento de servidor web em EC2" para o laboratório
prático da aula. Todos os artefatos de ataque são **inertes e marcados como LAB**.

## Conteúdo

```
lab-forense-aws/
├── README.md                       (este arquivo)
├── roteiro-lab-forense-aws.md      (roteiro passo a passo da aula)
├── terraform/                      (infraestrutura, dividida por assunto: ver terraform/README.md)
└── scripts/
    ├── userdata-victim.sh          (planta os artefatos na vítima Linux)
    ├── userdata-victim-windows.ps1 (planta os artefatos na vítima Windows, opcional)
    ├── userdata-forensic.sh        (prepara a estação forense)
    ├── simular-ataque.ps1          (gera rastros reais na conta: chave, recon, exfiltração)
    └── destruir-lab.ps1            (limpeza completa ao final da aula)
```

## O que mudou nesta versão

| Problema na versão anterior | Correção |
|---|---|
| `terraform destroy` falhava com a proteção contra terminação ligada | `scripts/destruir-lab.ps1` desliga a proteção, roda o destroy e oferece apagar snapshots e volumes dos alunos |
| Vítima e estação forense dividiam o papel IAM, e a vítima podia ler e sobrescrever evidências | Papéis separados: a vítima só grava em `memoria/`, sem listar, ler ou apagar |
| Bucket de evidências sem imutabilidade | Object Lock (GOVERNANCE), chave KMS própria e bloqueio de conexão sem TLS |
| Segredo da chave do `svc-backup-prod` em texto aberto no `.tfstate` | A chave é criada pelo `simular-ataque.ps1`, que não grava o segredo em lugar nenhum |
| CloudTrail sem eventos de dados do S3 e sem validação de integridade | Eventos de dados nos buckets de dados e de evidências, e `enable_log_file_validation` |
| Dependia da VPC padrão da conta | VPC própria, sem NAT, com o security group padrão vazio |
| Versão do Terraform e do provedor solta | `required_version` e provedor fixados, `.terraform.lock.hcl` no Git |
| Scripts `.sh` clonados no Windows vinham com CRLF e o user-data da vítima não rodava | `.gitattributes` força LF em `.sh`, `.py` e `.tf` |
| A vítima não tinha AWS CLI, então o envio do dump ao S3 falhava | AWS CLI v2 instalado nas instâncias Linux; swap de 2 GB na estação forense |
| Acentos embaralhados nos `.ps1` no Windows PowerShell 5.1 | Scripts gravados em UTF-8 com BOM |

E as extensões: vítima Windows opcional (`enable_windows_victim`), bucket de dados
fictícios para exfiltração, IMDSv2 obrigatório, Flow Logs com agregação de 1 minuto
e o `coleta/*/04-coleta-nuvem` (CloudTrail original com `validate-logs`, IAM, EC2
e manifesto SHA-256).

## Pré-requisitos

- Conta AWS de **treinamento** (não use produção).
- Terraform >= 1.5 e AWS CLI configurados na máquina do instrutor.
- Credenciais com permissão para EC2, S3, IAM, CloudTrail, GuardDuty, VPC.

## Antes de tudo: controle de custo

1. Crie um **AWS Budget** com alerta (ex.: US$ 20) em *Billing → Budgets*.
2. Use a região mais barata se latência não for problema (`us-east-1`).
3. Lembre que GuardDuty, CloudTrail (S3), EBS e instâncias geram custo.

## Deploy

```bash
cd terraform

# Descubra o IP público da sala (NUNCA use 0.0.0.0/0):
curl -s https://checkip.amazonaws.com

terraform init
terraform apply \
  -var="lab_cidr=SEU.IP.DA.SALA/32" \
  -var="region=sa-east-1" \
  -var="case_id=INC-001"
```

Se a conta **já tiver** um trail de organização ou GuardDuty habilitado, evite
conflitos com:

```bash
terraform apply -var="lab_cidr=.../32" \
  -var="enable_cloudtrail=false" -var="enable_guardduty=false"
```

Ao final, o Terraform imprime os IDs da vítima, da estação forense, o bucket de
evidências, a AZ e o ID do Security Group de quarentena — anote para o roteiro.

## Antes da aula: simular o ataque na conta

Pelo menos 1 hora antes da aula (para o CloudTrail entregar os arquivos e o
primeiro digest de integridade), rode:

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
.\scripts\simular-ataque.ps1
```

Ele cria uma chave para o `svc-backup-prod`, faz reconhecimento, copia os dados
fictícios do bucket de dados e tenta gravar no bucket de evidências. Anote o seu
IP público: é ele que aparece como `sourceIPAddress` do "atacante".

## Acesso às instâncias

Sem SSH aberto: o acesso é via **SSM Session Manager** (Console → Systems Manager
→ Session Manager → Start session) ou:

```bash
aws ssm start-session --target i-XXXXXXXX
```

## Reset entre turmas

```powershell
.\scripts\destruir-lab.ps1
cd terraform; terraform apply   # ambiente novinho
```

## ⚠️ Limpeza ao final (obrigatório)

```powershell
.\scripts\destruir-lab.ps1
```

O script desliga a proteção contra terminação da vítima (sem isso o `terraform
destroy` falha), roda o destroy e lista os snapshots e volumes com a tag `Case`
do caso para você confirmar a exclusão. Os dumps no bucket de evidências saem
junto com o bucket: o provedor ignora a retenção GOVERNANCE do Object Lock no
`force_destroy`, desde que sua credencial tenha `s3:BypassGovernanceRetention`
(administrador tem). A chave KMS fica agendada para exclusão em 7 dias.

Depois, confirme manualmente que nada ficou para trás (evita custo surpresa):

```bash
aws ec2 describe-instances --filters "Name=tag:Case,Values=INC-001" \
  --query 'Reservations[].Instances[].[InstanceId,State.Name]'
aws ec2 describe-snapshots --owner-ids self \
  --filters "Name=tag:Case,Values=INC-001"
aws ec2 describe-volumes --filters "Name=tag:Case,Values=INC-001"
aws iam list-users --query "Users[?starts_with(UserName,'svc-backup')]"
aws s3 ls | grep lab-forense
```

Apague o que os **alunos** criaram (snapshots, volumes-cópia, dumps no S3),
pois esses recursos não são gerenciados pelo Terraform.
