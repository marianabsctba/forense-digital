# Configuração do Terraform para Acessar a AWS

**Como o Terraform se autentica na AWS e provisiona a infraestrutura do laboratório**
Guia passo a passo para configurar o provider AWS, entender variáveis e rodar o ciclo `init → plan → apply → destroy`.

> **Autor:** Professor Diego Bispo
> **Disciplina:** Forense Digital — Coleta e Análise em Cloud (AWS)
> **Pré-requisitos:**
> - AWS CLI v2 instalado (ver `INSTALACAO.md`)
> - Credenciais AWS configuradas (ver `AWS-CREDENCIAIS.md`)
> - Terraform ≥ 1.5 instalado

---

## Sumário

- [1. Como o Terraform lê as credenciais AWS](#1-como-o-terraform-lê-as-credenciais-aws)
- [2. Estrutura mínima de um projeto Terraform](#2-estrutura-mínima-de-um-projeto-terraform)
- [3. Configurar o provider AWS](#3-configurar-o-provider-aws)
- [4. Usar um perfil nomeado (recomendado no laboratório)](#4-usar-um-perfil-nomeado-recomendado-no-laboratório)
- [5. Autenticação via variáveis de ambiente](#5-autenticação-via-variáveis-de-ambiente-alternativa)
- [6. Variáveis do laboratório (`terraform.tfvars`)](#6-variáveis-do-laboratório-terraformtfvars)
- [7. Ciclo de execução](#7-ciclo-de-execução-init--plan--apply--destroy)
- [8. Arquivos que NUNCA vão para o Git](#8-arquivos-que-nunca-vão-para-o-git)
- [9. Boas práticas](#9-boas-práticas)
- [10. Solução de problemas](#10-solução-de-problemas)

---

## 1. Como o Terraform lê as credenciais AWS

O Terraform **não pede** as chaves da AWS. Ele usa a mesma **cadeia de resolução de credenciais** do AWS CLI, na ordem:

1. **Argumentos explícitos** no bloco `provider` (❌ não recomendado — expõe chaves no código)
2. **Variáveis de ambiente** (`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_DEFAULT_REGION`)
3. **Arquivos `~/.aws/credentials` e `~/.aws/config`** (o que o `aws configure` gerou)
4. **IAM Role** anexada à instância EC2 (útil quando o Terraform roda dentro da AWS)

> [!TIP]
> Se o `aws sts get-caller-identity` funciona no seu terminal, o Terraform **também vai funcionar** — ele lê exatamente os mesmos arquivos. Sempre valide o CLI antes.

---

## 2. Estrutura mínima de um projeto Terraform

Um projeto Terraform típico (como o do laboratório) tem estes arquivos:

```text
lab-forense-aws/
├── main.tf              # Recursos: EC2, S3, VPC, CloudTrail, etc.
├── variables.tf         # Declaração de variáveis (tipos, defaults)
├── outputs.tf           # O que exibir ao final (IPs, nomes de bucket)
├── terraform.tfvars     # VALORES das variáveis (NÃO COMITAR)
├── .gitignore           # Ignora .tfstate, .tfvars, .terraform/
└── README.md
```

| Arquivo | Papel |
|---|---|
| `main.tf` | Descreve **o que** criar na AWS |
| `variables.tf` | Declara **quais** parâmetros o projeto aceita |
| `terraform.tfvars` | Define **valores** desses parâmetros (região, CIDR do laboratório, etc.) |
| `outputs.tf` | Exibe informações úteis após o `apply` |

---

## 3. Configurar o provider AWS

Dentro de `main.tf` (ou em um `providers.tf` separado), declare o provider:

```hcl
terraform {
  required_version = ">= 1.5"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}
```

> [!IMPORTANT]
> **Nunca** escreva `access_key` e `secret_key` diretamente no bloco `provider`. Isso viola o princípio de não versionar segredos e é o erro nº 1 em vazamentos de credencial no GitHub.

---

## 4. Usar um perfil nomeado (recomendado no laboratório)

Se você configurou um perfil `lab-forense` (ver `AWS-CREDENCIAIS.md`), diga ao provider para usá-lo:

```hcl
provider "aws" {
  region  = var.aws_region
  profile = "lab-forense"
}
```

Vantagens:

- Isola credenciais do laboratório da sua conta pessoal
- Torna explícito qual conta o Terraform vai modificar
- Evita `terraform apply` acidental na conta errada

Você também pode parametrizar o perfil em `variables.tf`:

```hcl
variable "aws_profile" {
  description = "Perfil AWS a ser usado pelo Terraform"
  type        = string
  default     = "lab-forense"
}
```

E referenciá-lo no provider:

```hcl
provider "aws" {
  region  = var.aws_region
  profile = var.aws_profile
}
```

---

## 5. Autenticação via variáveis de ambiente (alternativa)

Útil para ambientes de CI/CD ou testes pontuais, sem tocar em arquivos:

<details>
<summary><b>Linux / macOS</b></summary>

```bash
export AWS_ACCESS_KEY_ID=AKIAIOSFODNN7EXAMPLE
export AWS_SECRET_ACCESS_KEY=wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY
export AWS_DEFAULT_REGION=us-east-1

terraform plan
```
</details>

<details>
<summary><b>Windows PowerShell</b></summary>

```powershell
$env:AWS_ACCESS_KEY_ID="AKIAIOSFODNN7EXAMPLE"
$env:AWS_SECRET_ACCESS_KEY="wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY"
$env:AWS_DEFAULT_REGION="us-east-1"

terraform plan
```
</details>

Essas variáveis **têm prioridade** sobre o `~/.aws/credentials`. Quando você fecha o terminal, elas desaparecem — bom para uso descartável.

---

## 6. Variáveis do laboratório (`terraform.tfvars`)

O laboratório usa variáveis para permitir que cada turma tenha um dataset distinto. Exemplo de `terraform.tfvars`:

```hcl
# Região da AWS onde o laboratório será criado
aws_region = "us-east-1"

# Perfil AWS local
aws_profile = "lab-forense"

# CIDR da sala de aula (usado para restringir acesso à instância vítima)
lab_cidr = "203.0.113.0/24"

# Habilita CloudTrail (desative se a conta já tiver um trail)
enable_cloudtrail = true

# Habilita GuardDuty (desative se a conta já tiver ativo)
enable_guardduty = false

# Semente do gerador de logs — cada aluno deve receber uma diferente
log_seed = 42
```

> [!WARNING]
> **`terraform.tfvars` contém dados sensíveis** (CIDR da instituição, semente do dataset, flags de billing). Adicione-o ao `.gitignore` — nunca comite valores reais.

Alternativa: use `terraform.tfvars.example` no repositório, com valores fictícios, e instrua o aluno a copiá-lo:

```bash
cp terraform.tfvars.example terraform.tfvars
# edite terraform.tfvars com os valores da sua turma
```

---

## 7. Ciclo de execução (`init → plan → apply → destroy`)

### 7.1. `terraform init`

Baixa o provider AWS e inicializa o diretório de trabalho. Roda uma vez por projeto (ou quando o `required_providers` muda):

```bash
terraform init
```

Saída esperada termina com:

```text
Terraform has been successfully initialized!
```

### 7.2. `terraform validate`

Verifica a sintaxe dos arquivos `.tf` **sem contatar a AWS**:

```bash
terraform validate
```

### 7.3. `terraform plan`

Mostra **o que** o Terraform pretende criar, alterar ou destruir — sem aplicar. Sempre rode antes de `apply`:

```bash
terraform plan -out=lab.tfplan
```

Leia atentamente:

```text
Plan: 23 to add, 0 to change, 0 to destroy.
```

### 7.4. `terraform apply`

Executa o plano e cria os recursos:

```bash
terraform apply lab.tfplan
```

Ou, sem plano salvo:

```bash
terraform apply
# digite "yes" quando pedir confirmação
```

Ao final, os `outputs.tf` são exibidos:

```text
Outputs:

victim_instance_public_ip = "18.234.xxx.xxx"
evidence_bucket_name      = "lab-forense-evidencias-abc123"
forensic_station_id       = "i-0abc123..."
```

### 7.5. `terraform destroy`

**Sempre** rode ao final da aula para evitar cobranças:

```bash
terraform destroy
# digite "yes" para confirmar
```

> [!CAUTION]
> `destroy` apaga **tudo** que este projeto criou, inclusive o bucket de evidências. Se quiser preservar as evidências para pós-aula, baixe-as para a estação forense **antes** de destruir.

---

## 8. Arquivos que NUNCA vão para o Git

Crie ou atualize o `.gitignore` do projeto com:

```gitignore
# Terraform
.terraform/
.terraform.lock.hcl
*.tfstate
*.tfstate.*
*.tfstate.backup
*.tfplan
crash.log
crash.*.log

# Variáveis com valores reais
*.tfvars
!*.tfvars.example
!terraform.tfvars.example

# Credenciais
.env
.aws/
```

### Por que cada um é sensível

| Arquivo | Por que ignorar |
|---|---|
| `.terraform/` | Contém o provider AWS baixado (pesado, reproduzível com `terraform init`) |
| `*.tfstate` | **Contém secrets em texto puro** (senhas, chaves, IPs), representa o estado real da infra |
| `*.tfvars` | Valores reais de variáveis — muitas vezes sensíveis (CIDRs, seeds, flags) |
| `*.tfplan` | Plano compilado — pode conter valores sensíveis |
| `crash.log` | Stack traces com dados internos |

> [!WARNING]
> `terraform.tfstate` é o alvo mais comum de vazamento acidental. Se um dia você precisar compartilhar o estado entre alunos, use um **backend remoto** (S3 + DynamoDB), nunca o Git.

---

## 9. Boas práticas

- **Sempre** rode `terraform plan` antes de `apply`.
- **Versione** o `main.tf`, `variables.tf`, `outputs.tf` — nunca o `.tfstate`.
- Fixe a **versão do provider** (`version = "~> 5.0"`) para evitar surpresas.
- Use `terraform fmt` para padronizar a indentação:
  ```bash
  terraform fmt -recursive
  ```
- Rode `terraform destroy` ao final de cada sessão do laboratório — a conta AWS cobra por hora de EC2 mesmo que a instância esteja parada em alguns casos (EBS, IPs elásticos alocados).
- Use `terraform workspace` se precisar rodar múltiplas cópias do laboratório na mesma conta:
  ```bash
  terraform workspace new turma-a
  terraform workspace new turma-b
  ```
- Para produção real (fora do laboratório), migre o `.tfstate` para um **backend S3** com bloqueio no DynamoDB:
  ```hcl
  terraform {
    backend "s3" {
      bucket         = "meu-estado-terraform"
      key            = "lab-forense/terraform.tfstate"
      region         = "us-east-1"
      dynamodb_table = "terraform-locks"
      encrypt        = true
    }
  }
  ```

---

## 10. Solução de problemas

### `Error: No valid credential sources found`

Terraform não achou credenciais. Verifique nesta ordem:
```bash
aws sts get-caller-identity                     # CLI funciona?
aws sts get-caller-identity --profile lab-forense  # perfil funciona?
echo $AWS_PROFILE                               # variável está setada? (Linux/macOS)
```
Se o CLI responde e o Terraform não, você provavelmente esqueceu o `profile = "..."` no bloco `provider`.

### `Error: error configuring Terraform AWS Provider: failed to get shared config profile`

O perfil declarado no `provider` não existe em `~/.aws/credentials`. Confira:
```bash
cat ~/.aws/credentials
```
Rode `aws configure --profile lab-forense` se estiver faltando.

### `Error: UnauthorizedOperation` ou `AccessDenied`

O usuário IAM não tem permissão para a ação. Para o laboratório, garanta a policy `AdministratorAccess`. Em produção, adicione as permissões específicas que faltam.

### `Error acquiring the state lock`

Alguém (ou você mesmo, em outra janela) está rodando Terraform simultaneamente. Aguarde e tente de novo, ou force o desbloqueio (**cuidado**):
```bash
terraform force-unlock <LOCK_ID>
```

### `Error: Provider produced inconsistent final plan`

Provavelmente conflito de versão do provider. Rode:
```bash
rm -rf .terraform .terraform.lock.hcl
terraform init -upgrade
```

### `Your query returned no results`

O `plan` mostra `0 to add` mas você esperava recursos. Verifique se:
- Está no diretório correto (`ls *.tf`)
- O `terraform.tfvars` tem os valores esperados
- Não há `count = 0` ou `for_each` vazio nos recursos

### Custos inesperados após `destroy`

Nem tudo é destruído automaticamente:
- **Snapshots EBS** criados manualmente
- **AMIs** publicadas
- **Objetos S3** em buckets fora do Terraform
- **CloudWatch Logs** com retenção indefinida

Confira a aba **Billing** do console AWS após cada sessão.

---

<p align="center">
  <sub>Elaborado por <b>Professor Diego Bispo</b> — Forense Digital em Cloud (AWS)</sub>
</p>
