# Scripts de Coleta Forense — Caso INC-001

Scripts para as três coletas da **Fase 3 (Aquisição)** do laboratório, em duas linguagens: PowerShell (Windows) e Bash (Linux/macOS).

> **Autor:** Professor Diego Bispo
> **Disciplina:** Forense Digital — Coleta e Análise em Cloud (AWS)

---

## Estrutura da pasta

```text
coleta/
├── README.md
├── windows/
│   ├── 01-coleta-memoria.ps1      ← Fase 3.1: dump de memória via AVML + SSM
│   ├── 02-coleta-disco.ps1        ← Fase 3.2: snapshot EBS + cópia p/ forense
│   ├── 03-coleta-logs.ps1         ← Fase 3.3: GuardDuty + CloudTrail + Flow Logs
│   └── 04-coleta-nuvem.ps1        ← Fase 3.4: CloudTrail original + IAM + EC2 + manifesto
└── linux/
    ├── 01-coleta-memoria.sh
    ├── 02-coleta-disco.sh
    ├── 03-coleta-logs.sh
    └── 04-coleta-nuvem.sh
```

Cada trio (Windows/Linux) é funcionalmente **equivalente** — os alunos escolhem a linguagem da própria máquina.

---

## O que cada script faz

### 🧠 `01-coleta-memoria` — Dump de memória

1. Instala o **AVML** (Azure Volatile Memory Loader) na vítima via SSM
2. Executa AVML e gera `/tmp/memoria-INC-001-<timestamp>.lime`
3. Calcula SHA-256 **na origem** (antes de mover — princípio de integridade)
4. Upload para `s3://<bucket>/memoria/`
5. Baixa para a máquina de controle e **compara os hashes**
6. Registra tudo em `custody.csv`

**Duração:** ~3-5 min (dependendo do tamanho da memória)

### 💾 `02-coleta-disco` — Snapshot + cópia forense

1. Identifica o volume EBS raiz da vítima
2. Cria snapshot com tags de caso
3. Aguarda snapshot ficar `completed`
4. Cria **novo volume** a partir do snapshot na mesma AZ da forense
5. Anexa o volume à estação forense como `/dev/sdf`

**Duração:** ~5-15 min (depende do tamanho do disco)

> [!IMPORTANT]
> Este script **NÃO monta** o volume na forense — isso é feito manualmente pelo aluno como parte do roteiro, sempre em **modo read-only**:
> ```bash
> sudo mount -o ro,noexec,nodev /dev/xvdf1 /mnt/evidencia
> ```

### 📋 `03-coleta-logs` — GuardDuty + CloudTrail + VPC Flow Logs

1. Baixa todos os findings do GuardDuty (JSON)
2. Baixa eventos do CloudTrail da janela do incidente (JSON)
3. Baixa registros de VPC Flow Logs do CloudWatch (texto)
4. Upload de todos para `s3://<bucket>/logs/`
5. Calcula SHA-256 de cada arquivo e registra na custódia

**Duração:** ~1-2 min

### ☁️ `04-coleta-nuvem`: plano de controle da nuvem

1. Registra a identidade AWS de quem coleta
2. Baixa os **arquivos originais** do CloudTrail no S3 (inclusive eventos de dados, como o `GetObject` da exfiltração, que não aparecem no Event history)
3. Roda `aws cloudtrail validate-logs` e guarda o resultado (integridade comprovada pelos digests assinados da AWS)
4. Salva relatório de credenciais do IAM, autorizações da conta e chaves do `svc-backup-prod` com último uso
5. Salva instâncias, security groups, volumes, snapshots e configuração dos Flow Logs
6. Salva versões, Object Lock e criptografia do bucket de evidências
7. Gera `MANIFESTO.sha256`, registra tudo na custódia e envia para `s3://<bucket>/nuvem/<timestamp>/`

Se as variáveis ficarem com `XXXX`, o script lê os valores do `terraform output` do lab.

**Duração:** ~1-3 min

---

## Antes de rodar

### 1. Pré-requisitos

| Requisito | Windows | Linux |
|---|---|---|
| AWS CLI configurado | `aws sts get-caller-identity` | idem |
| Terraform já aplicado (você tem os outputs) | ✅ | ✅ |
| Instância vítima RODANDO | ✅ | ✅ |
| Agente SSM online (aguarde 2-3 min após `terraform apply`) | ✅ | ✅ |
| `jq` instalado | — | `sudo apt install -y jq` |

### 2. Preencher as variáveis no topo de cada script

Cada script tem um bloco de variáveis logo no início:

**PowerShell:**
```powershell
$CASE_ID          = "INC-001"
$VICTIM_INSTANCE  = "i-XXXXXXXXXXXXXXXXX"
$FORENSIC_INSTANCE= "i-XXXXXXXXXXXXXXXXX"
$EVIDENCE_BUCKET  = "lab-forense-evidencias-inc-001-XXXXXXXXXXXX"
$REGION           = "sa-east-1"
```

**Bash:**
```bash
CASE_ID="INC-001"
VICTIM_INSTANCE="i-XXXXXXXXXXXXXXXXX"
FORENSIC_INSTANCE="i-XXXXXXXXXXXXXXXXX"
EVIDENCE_BUCKET="lab-forense-evidencias-inc-001-XXXXXXXXXXXX"
REGION="sa-east-1"
```

Substitua pelos valores retornados pelo `terraform apply`. Para obter novamente sem reaplicar:

```powershell
cd C:\repositories\forense-digital\labs\aws\terraform
terraform output
```

---

## Execução

### Windows (PowerShell)

Abra o **PowerShell** e permita execução de scripts na sessão atual:

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass

cd .\coleta\windows
.\01-coleta-memoria.ps1
.\02-coleta-disco.ps1
.\03-coleta-logs.ps1
.\04-coleta-nuvem.ps1
```

### Linux / macOS (Bash)

```bash
chmod +x coleta/linux/*.sh
cd coleta/linux
./01-coleta-memoria.sh
./02-coleta-disco.sh
./03-coleta-logs.sh
./04-coleta-nuvem.sh
```

---

## Saídas

Os scripts criam esta estrutura na máquina de controle:

```text
~/forense/INC-001/                     (Windows: %USERPROFILE%\forense\INC-001\)
├── custody.csv                        ← cadeia de custódia (todos os itens)
├── memoria-INC-001-<timestamp>.lime   ← dump de memória
└── logs/
    ├── guardduty-findings-<ts>.json
    ├── cloudtrail-events-<ts>.json
    └── vpc-flow-logs-<ts>.txt
```

O disco não gera arquivo local — fica como **volume EBS anexado à forense**.

### Formato do `custody.csv`

```csv
timestamp,fase,item,path,size_bytes,sha256,operador
2026-07-10T20:15:00Z,aquisicao-memoria,memoria-INC-001-...lime,C:\Users\Diego\forense\INC-001\...,1073741824,a3f5...,diego
2026-07-10T20:22:15Z,aquisicao-disco,snapshot,snap-0abc123,-,-,diego
2026-07-10T20:22:16Z,aquisicao-disco,volume-copia,vol-0def456,-,-,diego
2026-07-10T20:30:42Z,aquisicao-logs,guardduty-findings,C:\Users\Diego\forense\INC-001\logs\...,12345,7c2e...,diego
```

Anexe este arquivo ao relatório pericial final (Fase 5).

---

## Solução de problemas

### `Agente SSM não está online`

Aguarde 2-3 minutos após o `terraform apply`. Se persistir, verifique:
```powershell
aws ssm describe-instance-information --region sa-east-1
```
Se a instância não aparecer, ela não tem a IAM role SSM correta — reveja o `main.tf`.

### `AccessDenied` no bucket S3

A IAM role da instância vítima só pode **gravar** no prefixo `memoria/` do bucket (`victim_evidence_put` no Terraform): não lista, não lê e não apaga. Se o upload da vítima der `AccessDenied`, confira se o destino começa com `memoria/`. Se der `AccessDenied`, é porque as credenciais do seu **AWS CLI local** (não da instância) é que não têm permissão. Confira que seu usuário IAM tem `AdministratorAccess` ou pelo menos `AmazonS3FullAccess`.

### `Snapshot falhou`

Snapshots de volumes grandes podem levar até 30 min na primeira vez. Se ficar em `pending` por mais de 30 min, cheque a região e as cotas na conta.

### Volume anexado mas não aparece na forense

O device pode aparecer como `/dev/xvdf1` (nome antigo) ou `/dev/nvme1n1p1` (Nitro). Na forense:
```bash
lsblk
sudo file -s /dev/nvme1n1p1   # confirma que é um FS Linux
```

### PowerShell: `.ps1 não é reconhecido...` ou bloqueado

Rode `Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass` antes. Isso libera **só a sessão atual** — mais seguro que alterar a política global.

### Bash: `jq: command not found`

```bash
sudo apt install -y jq      # Debian/Ubuntu
sudo yum install -y jq      # Amazon Linux/RHEL
brew install jq             # macOS
```

---

## Cadeia de custódia — princípios aplicados

Estes scripts seguem os princípios da **ISO/IEC 27037** e do **NIST SP 800-86**:

- **Integridade** — SHA-256 calculado **antes** e **depois** da transferência
- **Rastreabilidade** — cada ação registrada em CSV com timestamp UTC e operador
- **Não-repúdio** — hashes armazenados junto ao arquivo, tanto local quanto no S3 (via metadados do S3, adicionar depois se necessário)
- **Isolamento** — vítima nunca é alterada (só snapshot); volume forense montado read-only

---

<p align="center">
  <sub>Elaborado por <b>Professor Diego Bispo</b> — Forense Digital em Cloud (AWS)</sub>
</p>
