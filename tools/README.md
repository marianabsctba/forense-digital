# Ferramentas do Laboratório — Forense Digital em Nuvem (AWS)

**Guia central para instalar, configurar e validar todo o ambiente do laboratório.**
Comece por este arquivo e siga os guias específicos conforme a necessidade.

> **Autor:** Professor Diego Bispo
> **Disciplina:** Forense Digital — Coleta e Análise em Cloud (AWS)

---

## 📚 Guias neste diretório

| Arquivo | Quando usar |
|---|---|
| **README.md** *(você está aqui)* | Instalação geral de todas as ferramentas |
| [**AWS-CREDENCIAIS.md**](./AWS-CREDENCIAIS.md) | Depois de instalar o AWS CLI — para conectar sua conta AWS |
| [**TERRAFORM-WINDOWS.md**](./TERRAFORM-WINDOWS.md) | Instalação detalhada do Terraform no Windows (3 métodos) |
| [**TERRAFORM-AWS.md**](./TERRAFORM-AWS.md) | Depois das credenciais — para o Terraform autenticar na AWS e provisionar o laboratório |

### Ordem sugerida

```mermaid
graph LR
    A[README.md<br/>Instalação] --> B[AWS-CREDENCIAIS.md<br/>Configurar CLI]
    A --> C[TERRAFORM-WINDOWS.md<br/>Instalar no Windows]
    B --> D[TERRAFORM-AWS.md<br/>Provisionar laboratório]
    C --> D
```

---

## Sumário

- [1. Visão geral: o que instalar e onde](#1-visão-geral-o-que-instalar-e-onde)
- [2. Máquina de controle (a que roda o Terraform)](#2-máquina-de-controle-a-que-roda-o-terraform)
  - [2.1. AWS CLI v2](#21-aws-cli-v2)
  - [2.2. Terraform](#22-terraform)
  - [2.3. Python 3](#23-python-3-para-o-gerador-de-logs)
  - [2.4. Plugin do Session Manager (opcional)](#24-plugin-do-session-manager-opcional)
  - [2.5. Git (opcional)](#25-git-opcional)
- [3. Ferramentas de análise forense (estação Linux)](#3-ferramentas-de-análise-forense-estação-forense--linux)
  - [3.1. The Sleuth Kit](#31-the-sleuth-kit-análise-de-disco)
  - [3.2. Volatility 3](#32-volatility-3-análise-de-memória)
  - [3.3. Docker + Plaso](#33-docker--plaso-linha-do-tempo)
  - [3.4. AWS CLI na estação](#34-aws-cli-na-estação-para-baixar-evidências-do-s3)
- [4. Verificação final](#4-verificação-final)
- [5. Solução de problemas](#5-solução-de-problemas)
- [Checklist de instalação](#checklist-de-instalação)
- [Próximos passos](#-próximos-passos)

---

## 1. Visão geral: o que instalar e onde

O laboratório envolve duas frentes. Instale conforme o seu papel:

| Ferramenta | Onde instalar | Para quê |
|---|---|---|
| **AWS CLI** | Máquina de controle | Comandar a AWS |
| **Terraform** | Máquina de controle | Criar a infraestrutura |
| **Python 3** | Máquina de controle | Gerar os logs fictícios |
| Plugin Session Manager | Máquina de controle *(opcional)* | Acessar instâncias via CLI |
| Git | Máquina de controle *(opcional)* | Obter os arquivos |
| **Sleuth Kit** | Estação forense (Linux) | Análise de disco |
| **Volatility 3** | Estação forense (Linux) | Análise de memória |
| **Docker + Plaso** | Estação forense (Linux) | Linha do tempo |

> [!NOTE]
> As ferramentas de análise (Sleuth Kit, Volatility 3, Docker/Plaso) já são instaladas **automaticamente** na estação forense criada pelo laboratório. Só siga a [Parte 3](#3-ferramentas-de-análise-forense-estação-forense--linux) se quiser instalá-las na sua própria máquina Linux para analisar os logs offline, ou para verificar o que foi instalado.

---

## 2. Máquina de controle (a que roda o Terraform)

Instale estas ferramentas no seu computador. Ao final de cada uma, rode o comando de verificação.

### 2.1. AWS CLI v2

<details>
<summary><b>Windows</b></summary>

Baixe e execute o instalador:
<https://awscli.amazonaws.com/AWSCLIV2.msi>
</details>

<details>
<summary><b>macOS</b></summary>

Baixe e execute o pacote:
<https://awscli.amazonaws.com/AWSCLIV2.pkg>
</details>

<details>
<summary><b>Linux (x86_64)</b></summary>

```bash
curl "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o "awscliv2.zip"
unzip awscliv2.zip
sudo ./aws/install
```
</details>

**Verificar:**
```bash
aws --version
```

> [!TIP]
> Depois de instalar o AWS CLI, siga o guia [**AWS-CREDENCIAIS.md**](./AWS-CREDENCIAIS.md) para conectar sua conta.

---

### 2.2. Terraform

<details>
<summary><b>Windows</b> (com <code>winget</code>)</summary>

```powershell
winget install HashiCorp.Terraform
```

Sem `winget`: baixe o `.zip` em [developer.hashicorp.com/terraform/install](https://developer.hashicorp.com/terraform/install), extraia o `terraform.exe` e adicione ao `PATH`.
</details>

<details>
<summary><b>macOS</b> (com Homebrew)</summary>

```bash
brew tap hashicorp/tap
brew install hashicorp/tap/terraform
```
</details>

<details>
<summary><b>Linux</b> (Ubuntu/Debian)</summary>

```bash
wget -O- https://apt.releases.hashicorp.com/gpg | \
  sudo gpg --dearmor -o /usr/share/keyrings/hashicorp-archive-keyring.gpg

echo "deb [signed-by=/usr/share/keyrings/hashicorp-archive-keyring.gpg] \
  https://apt.releases.hashicorp.com $(lsb_release -cs) main" | \
  sudo tee /etc/apt/sources.list.d/hashicorp.list

sudo apt update && sudo apt install terraform
```
</details>

**Verificar:**
```bash
terraform -version
```

> [!TIP]
> **Está no Windows?** O guia [**TERRAFORM-WINDOWS.md**](./TERRAFORM-WINDOWS.md) traz três métodos completos (manual, `winget` e Chocolatey), com passo a passo do PATH e troubleshooting específico do Windows.

---

### 2.3. Python 3 (para o gerador de logs)

<details>
<summary><b>Windows</b></summary>

```powershell
winget install Python.Python.3.12
```
</details>

<details>
<summary><b>macOS</b></summary>

```bash
brew install python
```
</details>

<details>
<summary><b>Linux</b></summary>

Normalmente já vem instalado. Caso não:

```bash
sudo apt update && sudo apt install python3
```
</details>

**Verificar:**
```bash
python3 --version
```

---

### 2.4. Plugin do Session Manager (opcional)

Necessário apenas se você quiser acessar as instâncias pela linha de comando (`aws ssm start-session`). Pelo Console da AWS, não precisa.

<details>
<summary><b>Windows</b></summary>

Baixe e execute:
<https://s3.amazonaws.com/session-manager-downloads/plugin/latest/windows/SessionManagerPluginSetup.exe>
</details>

<details>
<summary><b>Linux</b> (Ubuntu/Debian)</summary>

```bash
curl "https://s3.amazonaws.com/session-manager-downloads/plugin/latest/ubuntu_64bit/session-manager-plugin.deb" \
  -o session-manager-plugin.deb
sudo dpkg -i session-manager-plugin.deb
```
</details>

**Verificar:**
```bash
session-manager-plugin --version
```

> [!TIP]
> Se algum link de download mudar, consulte a documentação oficial da [AWS](https://docs.aws.amazon.com/cli/) e da [HashiCorp](https://developer.hashicorp.com/terraform/install) — os métodos podem ser atualizados.

---

### 2.5. Git (opcional)

Útil para obter os arquivos do laboratório via repositório. Se você recebeu um `.zip`, pode pular.

<details>
<summary><b>Windows</b></summary>

```powershell
winget install Git.Git
```
</details>

<details>
<summary><b>macOS / Linux</b></summary>

```bash
# macOS
brew install git

# Linux (Ubuntu/Debian)
sudo apt install git
```
</details>

**Verificar:**
```bash
git --version
```

---

## 3. Ferramentas de análise forense (estação forense / Linux)

> [!IMPORTANT]
> Estas ferramentas **já vêm instaladas** na estação forense do laboratório. Siga esta parte apenas para:
> - Instalar em uma máquina Linux própria (ex.: analisar os logs offline), ou
> - Conferir/reinstalar em caso de problema.
>
> Comandos referenciam **Ubuntu/Debian**.

### 3.1. The Sleuth Kit (análise de disco)

```bash
sudo apt update && sudo apt install -y sleuthkit
```

**Verificar:**
```bash
fls -V
```

---

### 3.2. Volatility 3 (análise de memória)

```bash
sudo apt install -y python3-pip
python3 -m pip install --upgrade pip
python3 -m pip install volatility3
```

**Verificar:**
```bash
vol -h
```

> [!NOTE]
> Para analisar um dump de kernel de nuvem, o Volatility pode exigir a tabela de símbolos (ISF) do kernel. Veja a nota que a estação forense grava em `/root/LEIA-volatility-simbolos.txt`.

---

### 3.3. Docker + Plaso (linha do tempo)

```bash
sudo apt install -y docker.io
sudo systemctl enable --now docker
sudo docker pull log2timeline/plaso
```

**Verificar:**
```bash
sudo docker run log2timeline/plaso log2timeline.py --version
```

---

### 3.4. AWS CLI na estação (para baixar evidências do S3)

```bash
sudo apt install -y awscli
# ou use o instalador v2 da seção 2.1
```

**Verificar:**
```bash
aws --version
```

---

## 4. Verificação final

Na máquina de controle, confirme que tudo responde:

```bash
aws --version
terraform -version
python3 --version
```

Confirme também que o AWS CLI está conectado à sua conta (após rodar `aws configure`):

```bash
aws sts get-caller-identity
```

Saída esperada (exemplo):

```json
{
    "UserId": "AIDA...",
    "Account": "123456789012",
    "Arn": "arn:aws:iam::123456789012:user/seu-usuario"
}
```

> [!NOTE]
> Não sabe como configurar as credenciais AWS? Siga o guia [**AWS-CREDENCIAIS.md**](./AWS-CREDENCIAIS.md).

---

## 5. Solução de problemas

### `command not found` depois de instalar

Feche e reabra o terminal. Se persistir, a pasta do programa não está no `PATH` — reinstale ou ajuste o `PATH` manualmente.

### Erro de permissão no Docker (Linux)

Rode com `sudo`, ou adicione seu usuário ao grupo `docker`:

```bash
sudo usermod -aG docker $USER
```

Depois, **encerre a sessão e faça login novamente** para aplicar.

### `pip` reclama de *"externally managed environment"*

Use um ambiente virtual antes do `pip install`:

```bash
python3 -m venv venv
source venv/bin/activate
pip install volatility3
```

---

## Checklist de instalação

**Máquina de controle**

- [ ] AWS CLI instalado e respondendo (`aws --version`)
- [ ] Terraform instalado e respondendo (`terraform -version`)
- [ ] Python 3 instalado (`python3 --version`)
- [ ] Credenciais AWS configuradas → ver [AWS-CREDENCIAIS.md](./AWS-CREDENCIAIS.md)
- [ ] `aws sts get-caller-identity` retorna sua conta
- [ ] *(Opcional)* Plugin do Session Manager, se for usar a CLI
- [ ] *(Opcional)* Git, se for clonar o repositório

**Estação forense (apenas se instalar por conta própria)**

- [ ] Sleuth Kit (`fls -V`)
- [ ] Volatility 3 (`vol -h`)
- [ ] Docker + imagem do Plaso
- [ ] AWS CLI na estação

---

## 🚀 Próximos passos

Com tudo instalado, siga a sequência:

1. 🔑 **[Configurar credenciais AWS](./AWS-CREDENCIAIS.md)** — criar usuário IAM, gerar chaves e rodar `aws configure`
2. ⚙️ **[Configurar Terraform para acessar a AWS](./TERRAFORM-AWS.md)** — provider, variáveis e ciclo `init → plan → apply`
3. 🖥️ **[Instalação detalhada do Terraform no Windows](./TERRAFORM-WINDOWS.md)** — três métodos, incluindo o manual com PATH

Depois disso, siga o **tutorial do aluno** para provisionar a infraestrutura e rodar o laboratório completo.

---

<p align="center">
  <sub>Elaborado por <b>Professor Diego Bispo</b> — Forense Digital em Cloud (AWS)</sub>
</p>
