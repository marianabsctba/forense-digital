# Instalação do Terraform no Windows

**Como baixar o binário, colocar no PATH e validar**
Guia passo a passo para instalar o Terraform em Windows 10/11, com três métodos (manual, `winget` e Chocolatey).

> **Autor:** Professor Diego Bispo
> **Disciplina:** Forense Digital — Coleta e Análise em Cloud (AWS)

---

## Sumário

- [1. Como o Terraform é distribuído](#1-como-o-terraform-é-distribuído)
- [2. Método 1 — Instalação manual (ZIP + PATH)](#2-método-1--instalação-manual-zip--path)
- [3. Método 2 — Com `winget` (mais simples)](#3-método-2--com-winget-mais-simples)
- [4. Método 3 — Com Chocolatey](#4-método-3--com-chocolatey)
- [5. Verificação final](#5-verificação-final)
- [6. Como atualizar o Terraform](#6-como-atualizar-o-terraform)
- [7. Solução de problemas](#7-solução-de-problemas)

---

## 1. Como o Terraform é distribuído

Diferente de programas típicos, o Terraform **não tem instalador** (`.msi` ou `setup.exe`). Ele é um **binário único** chamado `terraform.exe`. "Instalar" significa apenas:

1. Baixar o `.zip` oficial
2. Extrair o `terraform.exe`
3. Colocar em uma pasta que esteja no **PATH** do Windows

O PATH é a lista de pastas onde o Windows procura programas quando você digita um comando no terminal. Se o `terraform.exe` estiver em uma pasta do PATH, você pode digitar `terraform` de qualquer lugar do sistema.

> [!TIP]
> Escolha **um** dos três métodos abaixo. Não precisa fazer todos. O método manual ensina o que acontece por baixo; o `winget` e o Chocolatey automatizam tudo.

---

## 2. Método 1 — Instalação manual (ZIP + PATH)

Recomendado se você **não tem permissão de administrador** ou quer entender exatamente o que está acontecendo.

### 2.1. Baixar o ZIP

1. Acesse: <https://developer.hashicorp.com/terraform/install>
2. Localize a seção **Windows**
3. Clique em **AMD64** (versão para PCs modernos de 64 bits)
4. Salve o arquivo em `Downloads` — algo como `terraform_1.9.8_windows_amd64.zip`

> [!NOTE]
> Se o seu Windows for **ARM64** (raro — Surface Pro X, alguns notebooks recentes), baixe a versão ARM64 correspondente.

### 2.2. Extrair o binário

1. Clique com o botão direito no `.zip` baixado → **Extrair Tudo...**
2. Dentro do ZIP existe **um único arquivo**: `terraform.exe`
3. Extraia para qualquer pasta temporária (ex.: `Downloads\terraform\`)

### 2.3. Criar uma pasta permanente

Escolha um local fixo para o binário. Duas opções comuns:

| Local | Quando escolher |
|---|---|
| `C:\terraform\` | Instalação para **todos os usuários** (precisa de admin) |
| `C:\Users\<seu-usuario>\terraform\` | Instalação **só para você** (sem admin) |

1. Abra o Explorador de Arquivos
2. Navegue até o local escolhido
3. Crie a pasta `terraform`
4. **Mova** (recorte e cole) o `terraform.exe` extraído para dentro dela

### 2.4. Adicionar a pasta ao PATH

**Para usuário atual (sem admin):**

1. Pressione **Windows + R**, digite `sysdm.cpl` e pressione **Enter**
2. Aba **Avançado** → botão **Variáveis de Ambiente...**
3. Em **Variáveis de usuário para \<seu-usuario\>**, selecione a linha `Path` e clique em **Editar...**
4. Clique em **Novo**
5. Cole o caminho completo da pasta que você criou. Exemplos:
   - `C:\Users\Diego\terraform`
   - `C:\terraform`
6. **OK** em todas as janelas abertas

**Para todos os usuários (com admin):**

Mesmo caminho, mas selecione `Path` em **Variáveis do sistema** em vez de **Variáveis de usuário**.

> [!IMPORTANT]
> **Feche todos os terminais abertos** (PowerShell, CMD, Windows Terminal, VS Code). O PATH é lido apenas quando o terminal inicia — janelas antigas continuam sem enxergar a alteração.

### 2.5. Testar

Abra um **novo** PowerShell (Menu Iniciar → digite `PowerShell` → **Enter**) e rode:

```powershell
terraform -version
```

Saída esperada:

```text
Terraform v1.9.8
on windows_amd64
```

Se apareceu isso, **está pronto**. Pule para a [Verificação final](#5-verificação-final).

---

## 3. Método 2 — Com `winget` (mais simples)

O `winget` é o gerenciador de pacotes oficial da Microsoft, já incluso no Windows 11 e nas versões recentes do Windows 10.

### 3.1. Verificar se o `winget` está disponível

Abra o PowerShell e rode:

```powershell
winget --version
```

Se retornar uma versão (ex.: `v1.9.25200`), pode prosseguir. Se disser que o comando não foi encontrado, atualize o **App Installer** pela Microsoft Store ou use o [Método 1](#2-método-1--instalação-manual-zip--path).

### 3.2. Instalar o Terraform

```powershell
winget install HashiCorp.Terraform
```

O `winget` cuida de tudo: baixa, extrai e adiciona ao PATH automaticamente.

### 3.3. Testar

**Feche e reabra o PowerShell** (o PATH foi alterado durante a instalação), depois rode:

```powershell
terraform -version
```

---

## 4. Método 3 — Com Chocolatey

Se você já usa o [Chocolatey](https://chocolatey.org/) para gerenciar pacotes:

```powershell
choco install terraform -y
```

**Reabra o PowerShell** e teste:

```powershell
terraform -version
```

Para atualizar depois:

```powershell
choco upgrade terraform -y
```

---

## 5. Verificação final

Independentemente do método usado, confirme que tudo funciona:

```powershell
# 1. O binário responde?
terraform -version

# 2. O Windows encontra o executável?
where.exe terraform

# 3. Um comando básico funciona?
terraform -help
```

Exemplo de saída de `where.exe terraform`:

```text
C:\terraform\terraform.exe
```

Se todos os três respondem sem erro, o Terraform está pronto para usar.

> [!TIP]
> Para o próximo passo — configurar o Terraform para acessar a AWS — veja `TERRAFORM-AWS.md` neste mesmo diretório.

---

## 6. Como atualizar o Terraform

### Método 1 (manual)

1. Baixe o novo ZIP no mesmo link: <https://developer.hashicorp.com/terraform/install>
2. Extraia e **substitua** o `terraform.exe` na pasta que você criou (ex.: `C:\terraform\`)
3. Pronto — o PATH continua o mesmo

### Método 2 (`winget`)

```powershell
winget upgrade HashiCorp.Terraform
```

### Método 3 (Chocolatey)

```powershell
choco upgrade terraform -y
```

---

## 7. Solução de problemas

### `terraform : O termo 'terraform' não é reconhecido como nome de cmdlet...`

O Windows não encontra o `terraform.exe`. Possíveis causas:

- Você **não reabriu** o PowerShell depois de alterar o PATH → feche e abra novamente
- A pasta com o `terraform.exe` **não foi adicionada** ao PATH → refaça o passo [2.4](#24-adicionar-a-pasta-ao-path)
- O caminho no PATH está **escrito errado** (espaço extra, letra trocada) → confira

Para diagnosticar, veja se o Windows enxerga o executável:

```powershell
where.exe terraform
```

Se responder `INFO: Could not find files...`, é o PATH mesmo.

### Verificar o PATH atual

```powershell
$env:PATH -split ';'
```

Isso lista todas as pastas do PATH, uma por linha. Confira se a pasta do Terraform aparece.

### O `winget install` falhou com "acesso negado"

Rode o PowerShell **como administrador**: Menu Iniciar → botão direito em **Windows PowerShell** → **Executar como administrador**.

### O antivírus barrou o `terraform.exe`

Alguns antivírus corporativos marcam binários da HashiCorp como suspeitos (falso positivo). Adicione a pasta `C:\terraform\` à lista de exceções, ou peça ao setor de TI.

### Instalei duas versões e o Windows está usando a errada

Rode:

```powershell
where.exe terraform
```

Se aparecerem **duas linhas**, há dois binários no PATH. A primeira linha é a que está sendo usada. Remova a pasta antiga do PATH ou apague o binário antigo.

### `terraform init` funciona, mas está muito lento

Não é problema de instalação — provavelmente é rede corporativa bloqueando o registro de providers da HashiCorp (`registry.terraform.io`). Fale com o setor de rede para liberar.

---

<p align="center">
  <sub>Elaborado por <b>Professor Diego Bispo</b> — Forense Digital em Cloud (AWS)</sub>
</p>
