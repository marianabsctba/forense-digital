# Pasta `terraform/` — Laboratório de Forense Digital em Nuvem (AWS)

Infraestrutura como código do laboratório **INC-001** (comprometimento de servidor web em EC2 com artefatos INERTES).

> **Autor:** Professor Diego Bispo
> **Disciplina:** Forense Digital — Coleta e Análise em Cloud (AWS)

---

## Estrutura da pasta

```text
terraform/
├── main.tf                     # Versões fixadas, provedor e tags padrão
├── variables.tf                # Variáveis do laboratório
├── rede.tf                     # VPC própria, sub-rede, rotas e security groups
├── s3.tf                       # Bucket de evidências (Object Lock + KMS) e bucket de dados
├── iam.tf                      # Papéis da vítima e da forense, usuário de persistência
├── ec2.tf                      # Vítima Linux, vítima Windows (opcional) e estação forense
├── logs.tf                     # CloudTrail, VPC Flow Logs e GuardDuty
├── outputs.tf                  # Saídas usadas no roteiro e nos scripts
├── .terraform.lock.hcl         # Versão exata do provedor (✅ comitar)
├── terraform.tfvars            # Valores REAIS (❌ NÃO comitar — no .gitignore)
├── terraform.tfvars.example    # Modelo público (✅ pode comitar)
├── .gitignore                  # Ignora .tfstate, .tfvars, .terraform/
└── README.md                   # Este arquivo
```

> [!IMPORTANT]
> Esta pasta espera encontrar os scripts de user-data em `../scripts/`:
> - `../scripts/userdata-victim.sh`
> - `../scripts/userdata-forensic.sh`
>
> - `../scripts/userdata-victim-windows.ps1` (só com `enable_windows_victim = true`)
>
> Se essa pasta não existir, o `terraform apply` falha ao ler os arquivos.

---

## O que este `main.tf` provisiona

| Recurso | Papel no laboratório |
|---|---|
| **VPC própria** (`10.42.0.0/16`, sem NAT) | Rede isolada do lab; não depende da VPC padrão |
| **EC2 vítima** (`t3.micro`, Ubuntu 22.04) | Servidor web comprometido com artefatos inertes |
| **EC2 vítima Windows** *(opcional, `t3.small`)* | Windows Server 2022 com artefatos inertes e auditoria ligada |
| **EC2 estação forense** (`t3.micro`) | Máquina do perito, com Sleuth Kit/Volatility/Plaso |
| **Bucket S3 de evidências** | Dumps e coletas, com Object Lock (GOVERNANCE) e chave KMS própria |
| **Bucket S3 de dados** | Dados fictícios da "empresa", alvo da exfiltração |
| **Security Group inicial** | Restringe acesso da vítima ao `lab_cidr` |
| **Security Group de quarentena** | Só egress 443 — aplicado na Fase 2 |
| **Papel IAM da vítima** | SSM + gravação só em `memoria/` (sem ler, listar ou apagar) |
| **Papel IAM da forense** | SSM + leitura e escrita de evidências + leitura do trail |
| **Usuário IAM `svc-backup-prod`** | IOC para CloudTrail (persistência do "atacante"); a chave vem do `simular-ataque.ps1` |
| **CloudTrail** *(opcional)* | Ações na conta, eventos de dados do S3 e validação de integridade |
| **VPC Flow Logs** *(opcional)* | Captura tráfego para análise de C2 e minerador |
| **GuardDuty** *(opcional)* | Findings para a Fase 1 (identificação) |

---

## 💰 Nível gratuito (Free Tier) da AWS

Este laboratório foi configurado para caber no **AWS Free Tier** quando a conta é nova (primeiros 12 meses):

| Recurso | Uso do lab | Free tier | Observação |
|---|---|---|---|
| **EC2 `t3.micro`** | 2 instâncias | 750h/mês | 2 instâncias × 24h = 48h/dia → ~15 dias/mês grátis |
| **EBS gp3** | 12 GB (vítima) + 20 GB (forense) = 32 GB | 30 GB/mês | 2 GB acima → ~US$ 0,20/mês |
| **S3** | Bucket de evidências | 5 GB | Dumps grandes podem estourar |
| **CloudTrail** | 1 trail | 1º trail grátis | Só armazenamento S3 do trail cobra |
| **VPC Flow Logs** | 7 dias retenção | 5 GB CloudWatch | Fica na faixa |
| **GuardDuty** | 30 dias trial | 30 dias grátis | Depois cobra por evento |

> [!WARNING]
> **Contas com mais de 12 meses NÃO têm free tier de EC2.** Nesses casos, o custo estimado é de ~US$ 0,013/h por instância = ~US$ 0,03/h no total do lab rodando. Um dia inteiro ≈ US$ 0,70.

### Limitações do `t3.micro` (1 GB RAM)

- **Volatility 3** pode dar out-of-memory em dumps > 500 MB. Use amostras menores ou filtre por processo.
- **Plaso via Docker** é o mais crítico — pode ser morto pelo OOM killer no meio do timeline. Se acontecer, edite `terraform.tfvars`:
  ```hcl
  instance_type_forensic = "t3.small"
  ```
  E rode `terraform apply` (recria só a instância forense em ~2 min).
- **Sleuth Kit** roda tranquilo.

> [!TIP]
> Para amenizar o OOM no `t3.micro`, adicione swap na estação forense (no `userdata-forensic.sh`):
> ```bash
> fallocate -l 2G /swapfile && chmod 600 /swapfile
> mkswap /swapfile && swapon /swapfile
> echo '/swapfile none swap sw 0 0' >> /etc/fstab
> ```

---

## Antes de rodar

**Pré-requisitos** (ver documentação em [`../../../tools/`](../../../tools/)):

- [x] AWS CLI instalado e conectado (`aws sts get-caller-identity` funcionando)
- [x] Terraform ≥ 1.5 no PATH (`terraform -version`)
- [x] Pasta `../scripts/` existe com `userdata-victim.sh` e `userdata-forensic.sh`
- [x] **AWS Budget** criado com alerta na conta (ex.: US$ 20)

---

## Configurar antes do primeiro `apply`

### 1. Ajustar o CIDR da sala

Edite `terraform.tfvars` e altere `lab_cidr` para o CIDR da rede autorizada:

```hcl
lab_cidr = "168.196.214.0/24"
```

Descubra o IP público atual em: <https://checkip.amazonaws.com>

> [!WARNING]
> **NUNCA** use `0.0.0.0/0` — isso libera a instância vítima para o mundo inteiro. Use `/32` para um IP único ou `/24` para uma faixa da mesma rede.

### 2. (Opcional) Ajustar a região

Descomente e altere no `terraform.tfvars`:

```hcl
region = "us-east-1"
```

---

## Comandos do ciclo

### Inicializar (uma vez)

```powershell
terraform init
```

### Ver o que vai ser criado (sem criar)

```powershell
terraform plan
```

Deve terminar com algo como `Plan: 43 to add, 0 to change, 0 to destroy.` com as opções padrão (44 com a vítima Windows).

### Provisionar

```powershell
terraform apply
# digite "yes" para confirmar
```

Ao final, o Terraform imprime os outputs — anote:

```text
availability_zone     = "sa-east-1a"
evidence_bucket       = "lab-forense-evidencias-inc-001-123456789012"
forensic_instance_id  = "i-0abc..."
quarantine_sg_id      = "sg-0def..."
victim_instance_id    = "i-0123..."
victim_private_ip     = "172.31.x.x"
victim_public_ip      = "54.x.x.x"
```

### Se a conta já tem CloudTrail ou GuardDuty ativos

Edite `terraform.tfvars` e descomente:

```hcl
enable_cloudtrail = false
enable_guardduty  = false
```

Depois rode `terraform apply` novamente.

### Reset entre turmas

```powershell
..\scripts\destruir-lab.ps1
terraform apply
```

### ⚠️ Limpeza obrigatória ao final da aula

```powershell
..\scripts\destruir-lab.ps1
# digite "yes" quando o terraform destroy pedir
```

Um `terraform destroy` direto **falha** se ninguém desligou a proteção contra
terminação da vítima (`OperationNotPermitted`). O script desliga antes e, no fim,
oferece apagar os snapshots e volumes com a tag `Case` criados pelos alunos.

Depois, confirme manualmente que nada ficou para trás:

```powershell
aws ec2 describe-instances --filters "Name=tag:Case,Values=INC-001" `
  --query "Reservations[].Instances[].[InstanceId,State.Name]"

aws ec2 describe-snapshots --owner-ids self `
  --filters "Name=tag:Case,Values=INC-001"

aws s3 ls | Select-String "lab-forense"
```

Apague o que os **alunos** criaram (snapshots manuais, dumps no S3) — esses recursos não são gerenciados por este Terraform.

---

## Acesso às instâncias (sem SSH)

Sem chave SSH aberta — acesso via **SSM Session Manager**:

**Pelo Console:** Systems Manager → Session Manager → Start session

**Pelo CLI:**
```powershell
aws ssm start-session --target i-XXXXXXXX
```

---

## Solução de problemas

### `Enter a value:` toda vez que rodo `plan`

O `terraform.tfvars` não existe ou o `lab_cidr` está ausente nele. Confira:

```powershell
type terraform.tfvars
```

### `Error: reading Ubuntu AMI: no results found`

A região não tem a AMI Ubuntu 22.04 mais recente com esse padrão de nome. Troque a `region` no `.tfvars` para `us-east-1` ou `sa-east-1`.

### `Error: creating GuardDuty Detector: BadRequestException: The request failed because a detector already exists`

A conta já tem GuardDuty ativo. Edite o `.tfvars`:
```hcl
enable_guardduty = false
```

### `Error: reading file: ../scripts/userdata-victim.sh: no such file`

A pasta `../scripts/` não existe ou está incompleta. Confira que os arquivos `userdata-victim.sh` e `userdata-forensic.sh` estão em `../scripts/`.

---

<p align="center">
  <sub>Elaborado por <b>Professor Diego Bispo</b> — Forense Digital em Cloud (AWS)</sub>
</p>
