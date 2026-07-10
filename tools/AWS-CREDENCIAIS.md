# Configuração das Credenciais AWS

**Como conectar o AWS CLI à sua conta com segurança**
Guia passo a passo para configurar credenciais IAM e validar o acesso antes de provisionar o laboratório.

> **Autor:** Professor Diego Bispo
> **Disciplina:** Forense Digital — Coleta e Análise em Cloud (AWS)
> **Pré-requisito:** AWS CLI v2 já instalado (ver `INSTALACAO.md`)

---

## Sumário

- [1. Visão geral](#1-visão-geral)
- [2. Criar um usuário IAM (recomendado)](#2-criar-um-usuário-iam-recomendado)
- [3. Gerar chaves de acesso](#3-gerar-chaves-de-acesso-access-keys)
- [4. Configurar o AWS CLI](#4-configurar-o-aws-cli)
- [5. Onde ficam as credenciais](#5-onde-ficam-as-credenciais)
- [6. Múltiplos perfis (opcional)](#6-múltiplos-perfis-opcional)
- [7. Validar o acesso](#7-validar-o-acesso)
- [8. Boas práticas de segurança](#8-boas-práticas-de-segurança)
- [9. Solução de problemas](#9-solução-de-problemas)

---

## 1. Visão geral

O AWS CLI (e o Terraform) precisa de duas informações para agir em nome da sua conta:

| Item | O que é |
|---|---|
| **Access Key ID** | Identificador público da sua chave (parecido com um usuário) |
| **Secret Access Key** | Senha da chave — **secreta**, nunca compartilhe |

Essas chaves são geradas para um **usuário IAM** (nunca use as chaves da conta *root*).

> [!WARNING]
> **Nunca** use as credenciais do usuário *root* da conta AWS para o laboratório. Elas têm poder total e, se vazarem, comprometem toda a conta. Sempre crie um usuário IAM dedicado.

---

## 2. Criar um usuário IAM (recomendado)

1. Faça login no **Console AWS** com o usuário *root* (só desta vez).
2. No menu de busca, digite **IAM** e abra o serviço.
3. No painel esquerdo, clique em **Users** → **Create user**.
4. Preencha:
   - **User name:** `lab-forense-admin` (ou nome de sua preferência)
   - **Provide user access to the AWS Management Console:** *opcional* — marque se quiser acessar o Console com esse usuário também.
5. Clique em **Next**.
6. Em **Permissions options**, escolha **Attach policies directly**.
7. Marque a policy **`AdministratorAccess`**.

   > [!NOTE]
   > Para um laboratório em conta isolada, `AdministratorAccess` simplifica o setup. Em ambientes reais, aplique o **princípio do menor privilégio** — conceda só o necessário.

8. Avance, revise e clique em **Create user**.

---

## 3. Gerar chaves de acesso (Access Keys)

Com o usuário criado:

1. Na lista de usuários, clique no nome do usuário recém-criado.
2. Vá para a aba **Security credentials**.
3. Role até **Access keys** e clique em **Create access key**.
4. Em **Use case**, escolha **Command Line Interface (CLI)**.
5. Marque a caixa de confirmação e clique em **Next**.
6. *(Opcional)* Adicione uma tag descritiva (`lab-forense`).
7. Clique em **Create access key**.
8. **Anote imediatamente:**
   - **Access key ID** (ex.: `AKIAIOSFODNN7EXAMPLE`)
   - **Secret access key** (ex.: `wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY`)

> [!IMPORTANT]
> A **Secret Access Key** é exibida **apenas uma vez**. Se você fechar a janela sem copiar, precisará gerar uma nova chave. Guarde em um gerenciador de senhas — **nunca** em texto puro, e-mail ou repositório Git.

---

## 4. Configurar o AWS CLI

No terminal (Windows PowerShell, macOS Terminal ou Linux), rode:

```bash
aws configure
```

O CLI vai perguntar quatro coisas:

```text
AWS Access Key ID [None]: AKIAIOSFODNN7EXAMPLE
AWS Secret Access Key [None]: wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY
Default region name [None]: us-east-1
Default output format [None]: json
```

| Campo | O que preencher |
|---|---|
| **Access Key ID** | A chave gerada no passo 3 |
| **Secret Access Key** | O segredo gerado no passo 3 |
| **Default region** | Região onde o laboratório será provisionado (ex.: `us-east-1`, `sa-east-1`) |
| **Default output** | `json` (recomendado), `table` ou `text` |

> [!TIP]
> A região `us-east-1` (Norte da Virgínia) costuma ter todos os serviços disponíveis primeiro e é a padrão de muitos tutoriais. Para menor latência no Brasil, use `sa-east-1` (São Paulo) — confirme que todos os serviços do laboratório existem nela.

---

## 5. Onde ficam as credenciais

O `aws configure` grava dois arquivos no seu **diretório pessoal**:

| Sistema | Caminho |
|---|---|
| Linux / macOS | `~/.aws/credentials` e `~/.aws/config` |
| Windows | `C:\Users\<seu-usuario>\.aws\credentials` e `C:\Users\<seu-usuario>\.aws\config` |

**Exemplo de `~/.aws/credentials`:**

```ini
[default]
aws_access_key_id = AKIAIOSFODNN7EXAMPLE
aws_secret_access_key = wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY
```

**Exemplo de `~/.aws/config`:**

```ini
[default]
region = us-east-1
output = json
```

> [!WARNING]
> Esses arquivos estão em **texto puro**. Nunca os copie para dentro de um repositório Git. Se sua estação for compartilhada, restrinja permissões:
> ```bash
> chmod 600 ~/.aws/credentials ~/.aws/config
> ```

---

## 6. Múltiplos perfis (opcional)

Se você trabalha com mais de uma conta AWS (ex.: laboratório e conta pessoal), crie **perfis nomeados**:

```bash
aws configure --profile lab-forense
```

Isso adiciona um bloco `[lab-forense]` aos arquivos de credenciais:

```ini
[default]
aws_access_key_id = AKIA...conta-pessoal
aws_secret_access_key = ...

[lab-forense]
aws_access_key_id = AKIA...conta-do-laboratorio
aws_secret_access_key = ...
```

Para usar o perfil em um comando:

```bash
aws s3 ls --profile lab-forense
```

Para deixá-lo como padrão da sessão de terminal atual:

<details>
<summary><b>Linux / macOS</b></summary>

```bash
export AWS_PROFILE=lab-forense
```
</details>

<details>
<summary><b>Windows PowerShell</b></summary>

```powershell
$env:AWS_PROFILE="lab-forense"
```
</details>

---

## 7. Validar o acesso

Confirme que o CLI está autenticado corretamente:

```bash
aws sts get-caller-identity
```

Saída esperada:

```json
{
    "UserId": "AIDAEXAMPLEUSERID",
    "Account": "123456789012",
    "Arn": "arn:aws:iam::123456789012:user/lab-forense-admin"
}
```

Se o `Arn` mostra seu usuário IAM e o `Account` mostra o número da sua conta, **está tudo certo**.

Teste também uma operação simples de leitura:

```bash
aws ec2 describe-regions --output table
```

Se listar as regiões da AWS sem erro, o CLI tem permissão e conectividade.

---

## 8. Boas práticas de segurança

- **Nunca** cometa arquivos `.aws/credentials`, `.env`, `.tfvars` ou qualquer coisa que contenha chaves no Git.
- Adicione ao seu `.gitignore`:
  ```gitignore
  .aws/
  *.tfvars
  .env
  ```
- **Rode chaves periodicamente** (a cada 90 dias): gere uma nova, atualize os sistemas, depois desative a antiga.
- **Habilite MFA** no usuário IAM que você criou (aba *Security credentials* → *Assigned MFA device*).
- Ao **encerrar o laboratório**, desative ou apague as chaves de acesso no console IAM.
- Considere variáveis de ambiente para uso pontual, sem gravar em disco:

  <details>
  <summary><b>Linux / macOS</b></summary>

  ```bash
  export AWS_ACCESS_KEY_ID=AKIA...
  export AWS_SECRET_ACCESS_KEY=...
  export AWS_DEFAULT_REGION=us-east-1
  ```
  </details>

  <details>
  <summary><b>Windows PowerShell</b></summary>

  ```powershell
  $env:AWS_ACCESS_KEY_ID="AKIA..."
  $env:AWS_SECRET_ACCESS_KEY="..."
  $env:AWS_DEFAULT_REGION="us-east-1"
  ```
  </details>

> [!TIP]
> Para ambientes corporativos, prefira **AWS IAM Identity Center (SSO)** com `aws configure sso` em vez de chaves de longa duração. As chaves geradas passam a ser temporárias e rotacionam sozinhas.

---

## 9. Solução de problemas

### `Unable to locate credentials`

O CLI não encontrou os arquivos. Verifique:
```bash
ls -la ~/.aws/          # Linux/macOS
dir %USERPROFILE%\.aws  # Windows
```
Se estiverem faltando, rode `aws configure` novamente.

### `An error occurred (InvalidClientTokenId)`

A **Access Key ID** está errada ou foi desativada no IAM. Gere uma nova.

### `An error occurred (SignatureDoesNotMatch)`

A **Secret Access Key** está errada — provavelmente foi copiada com espaços em branco ou incompleta. Reveja o arquivo `~/.aws/credentials`.

### `An error occurred (AccessDenied)` ao provisionar

O usuário existe, mas não tem permissão para a ação. Para o laboratório, garanta que a policy `AdministratorAccess` está anexada.

### O comando usa a conta errada

Você tem múltiplos perfis e o CLI está pegando o `default`. Especifique explicitamente:
```bash
aws sts get-caller-identity --profile lab-forense
```

---

<p align="center">
  <sub>Elaborado por <b>Professor Diego Bispo</b> — Forense Digital em Cloud (AWS)</sub>
</p>
