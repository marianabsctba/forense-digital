# Gabarito do Instrutor — Caso INC-001
### Forense Digital em Nuvem (AWS) — uso EXCLUSIVO do instrutor

> Este documento traz a solução do laboratório: a linha do tempo correta, os
> indicadores de comprometimento (IOCs), os comandos que isolam cada evidência
> e as respostas esperadas. Não distribua aos alunos antes da correção.

---

## 1. Indicadores de comprometimento (IOCs) consolidados

| Tipo | Indicador | Onde aparece |
|---|---|---|
| IP do atacante | `203.0.113.10` | Apache, CloudTrail, VPC Flow, auth.log |
| IP do pool de mineração | `198.51.100.23:3333` | VPC Flow, GuardDuty |
| Webshell | `/var/www/html/uploads/wp-conf.php` | disco, Apache |
| Falso minerador | processo/binário `.kdevtmpfsi` | disco, memória, auth.log |
| Config do minerador | `/etc/.miner.conf` | disco |
| Persistência (cron) | `/etc/cron.d/apache-update` | disco, auth.log |
| Persistência (systemd) | `sys-health.service` | disco, auth.log |
| Persistência (SSH) | chave extra em `authorized_keys` | disco |
| Persistência (IAM) | usuário `svc-backup-prod` + chave | CloudTrail, IAM |
| Conta comprometida | `maria.devops` (usada do IP do atacante) | CloudTrail |

> **Ponto-chave de correlação:** o usuário `maria.devops` é legítimo, mas as
> chamadas que criam o `svc-backup-prod` partem do IP `203.0.113.10`. O aluno
> deve concluir que as credenciais de `maria.devops` foram comprometidas — não
> que ela é a atacante.

---

## 2. Linha do tempo correta (UTC, 18/11/2025)

| Hora | Evento | Fonte |
|---|---|---|
| 03:11:00 | `POST /upload.php` — upload da webshell | Apache |
| 03:12:55 | `GET /uploads/wp-conf.php?probe=1` — verifica a webshell | Apache |
| 03:13:40 | `POST /uploads/wp-conf.php` — execução de comando | Apache |
| 03:14:07 | `GET /uploads/wp-conf.php?dl=db.sql` (90.211 bytes) — exfiltração | Apache + VPC Flow (inbound 90 KB) |
| 03:14:07 | `CreateUser svc-backup-prod` (por maria.devops, do IP atacante) | CloudTrail |
| 03:14:10 | `CreateAccessKey` para svc-backup-prod | CloudTrail |
| 03:14:16 | `AttachUserPolicy AdministratorAccess` | CloudTrail |
| 03:15:00 | `sudo COMMAND=/usr/local/bin/.kdevtmpfsi` + `sys-health.service` iniciado | auth.log |
| 03:16:00+ | Conexões do minerador para `198.51.100.23:3333` | VPC Flow |
| 03:15:00+ | Beacon a cada 5 min para `203.0.113.10:80` (cron `curl .../c2`) | VPC Flow + auth.log |
| 03:20:07 | `GetCallerIdentity` (recon com a nova chave svc-backup-prod) | CloudTrail |
| 03:21:07 | `ListBuckets` (recon) | CloudTrail |
| 03:15:00 | GuardDuty: chamada de IP malicioso | GuardDuty |
| 03:30:00 | GuardDuty: comunicação com pool de criptomoeda | GuardDuty |

**Narrativa esperada:** exploração da aplicação web → upload e uso da webshell →
exfiltração de dados → persistência na conta (IAM) usando credenciais roubadas →
persistência e mineração no host → reconhecimento com a nova chave.

> Os horários variam alguns minutos se o aluno gerou os logs com outro `--seed`.
> O que deve permanecer é a **ordem** e a **correlação** entre as fontes.

---

## 3. Comandos de detecção (por fonte)

Os comandos abaixo rodam na estação forense (que já tem `jq`, `awk`, `grep`).
Ajuste o caminho para a pasta dos logs.

### 3.1 CloudTrail — persistência IAM e credencial comprometida
```bash
# Todas as ações vindas do IP do atacante
jq -r '.Records[] | select(.sourceIPAddress=="203.0.113.10")
       | "\(.eventTime)  \(.eventName)  \(.userIdentity.userName)"' cloudtrail.json

# Especificamente a criação de usuário/chave e a política anexada
jq -r '.Records[] | select(.eventName=="CreateUser" or .eventName=="CreateAccessKey"
       or .eventName=="AttachUserPolicy") | "\(.eventTime) \(.eventName)
       \(.requestParameters)"' cloudtrail.json
```
**Esperado:** `CreateUser` → `CreateAccessKey` → `AttachUserPolicy(AdministratorAccess)`
para `svc-backup-prod`, por `maria.devops`, do IP `203.0.113.10`; depois
`GetCallerIdentity`/`ListBuckets` já como `svc-backup-prod`.

*Equivalente na AWS ao vivo:*
```bash
aws cloudtrail lookup-events \
  --lookup-attributes AttributeKey=EventName,AttributeValue=CreateUser
```

### 3.2 Apache — exploração da webshell e exfiltração
```bash
grep -E "upload.php|wp-conf.php" apache-access.log
# Destaque a exfiltração pela resposta anômala (~90 KB):
awk '$10 > 50000 {print}' apache-access.log
```
**Esperado:** as quatro requisições da sequência de exploração; a última
(`?dl=db.sql`, 90.211 bytes) é a exfiltração.

### 3.3 VPC Flow Logs — C2 e mineração
```bash
# Tráfego envolvendo o IP do atacante (beacon e exfil)
awk '$4=="203.0.113.10" || $5=="203.0.113.10"' vpc-flow-logs.txt

# Conexões do minerador (porta 3333)
awk '$7==3333 {print $4" -> "$5":"$7}' vpc-flow-logs.txt
```
**Esperado:** entrada de ~90 KB do atacante (exfil), beacons de saída periódicos
de 240 bytes para `203.0.113.10:80`, e múltiplas conexões para `198.51.100.23:3333`.

*Equivalente no CloudWatch Logs Insights:*
```
fields @timestamp, srcAddr, dstAddr, dstPort, action
| filter dstAddr = "198.51.100.23" or dstAddr = "203.0.113.10"
| sort @timestamp asc
```

### 3.4 auth.log — execução do minerador e persistência
```bash
grep -E "kdevtmpfsi|/c2|sys-health" auth.log
```
**Esperado:** `sudo ... COMMAND=/usr/local/bin/.kdevtmpfsi`, início do
`sys-health.service` e as execuções do cron chamando `curl .../c2`.

### 3.5 GuardDuty — findings
```bash
jq -r '.Findings[] | "[sev \(.Severity)] \(.Type) :: \(.Title)"' guardduty-findings.json
```
**Esperado:** `CryptoCurrency:EC2/BitcoinTool.B!DNS` (sev 8) e
`UnauthorizedAccess:IAMUser/MaliciousIPCaller.Custom` (sev 7).

---

## 4. Achados esperados no disco (estação forense)

Após montar a imagem em `/mnt/evidence`, o aluno deve localizar:

```bash
# Webshell e decodificação do payload (metodologia)
cat /mnt/evidence/var/www/html/uploads/wp-conf.php
grep -o '"[A-Za-z0-9+/=]\{16,\}"' /mnt/evidence/var/www/html/uploads/wp-conf.php \
  | tr -d '"' | base64 -d          # decodifica para o marcador de LAB

# Persistência
cat /mnt/evidence/etc/cron.d/apache-update
cat /mnt/evidence/etc/systemd/system/sys-health.service
cat /mnt/evidence/home/ubuntu/.ssh/authorized_keys
ls -la /mnt/evidence/usr/local/bin/.kdevtmpfsi /mnt/evidence/etc/.miner.conf

# História do atacante e logs do exploit
cat /mnt/evidence/root/.bash_history
tail /mnt/evidence/var/log/apache2/access.log
```
**Observação didática:** o `wp-conf.php` do laboratório é inerte — o base64
decodifica para um marcador benigno. O objetivo é o aluno praticar o método
(achar arquivo suspeito → decodificar → reconhecer o padrão de webshell), não
executar nada. Todos os artefatos têm data de modificação `2025-11-18 03:14:07`.

---

## 5. Achados esperados na memória (Volatility 3)

```bash
vol -f mem-INC-001.lime linux.pslist.PsList      # processo .kdevtmpfsi ativo
vol -f mem-INC-001.lime linux.pstree.PsTree       # lançado via systemd/cron
vol -f mem-INC-001.lime linux.bash.Bash           # comandos do atacante na RAM
vol -f mem-INC-001.lime linux.lsof.Lsof           # sockets p/ pool/beacon
```
**Esperado:** o processo do falso minerador em execução; no laboratório ao vivo,
ele não estabelece conexões reais (o destino é um IP de documentação), então
discuta com a turma a diferença entre o artefato de memória e o de rede.

---

## 6. Respostas às perguntas de discussão

**Por que não desligar a instância na contenção?** Desligar zera a RAM, que é a
evidência mais volátil (processos, chaves, conexões). A quarentena por Security
Group interrompe o dano preservando a máquina viva.

**O que o GuardDuty vê e o que ele não vê?** Ele sinaliza padrões (mineração, IP
malicioso), mas não reconstrói a autoria detalhada das ações na conta — para isso
o CloudTrail é insubstituível.

**O snapshot é admissível como prova?** Sim, desde que a integridade seja
comprovável: hash da imagem, versionamento do bucket e registro de cadeia de
custódia ligando quem coletou, quando e com qual método.

**maria.devops é a atacante?** Não. As credenciais dela foram usadas de um IP
externo anômalo. É um caso de credencial comprometida — o aluno deve chegar a
essa conclusão pela correlação IP × usuário no CloudTrail.

---

## 7. Rubrica de correção sugerida

| Critério | Peso | O que verificar |
|---|---|---|
| Aquisição correta | 25% | Memória antes do disco; snapshot→imagem→hash; montagem RO |
| Cadeia de custódia | 20% | Todos os artefatos com origem, hash, coletor, data |
| Linha do tempo | 25% | Ordem e correlação entre as fontes (não só listar eventos) |
| Identificação dos IOCs | 20% | Todos os IOCs da seção 1 encontrados e justificados |
| Relatório e conclusões | 10% | Clareza, conclusão sobre credencial comprometida, recomendações |

> Penalize a montagem do disco sem `ro,noload` (altera a evidência) e a captura
> de memória feita depois de mexer no sistema (contaminação da RAM).

---

## 8. Rastros reais na conta (scripts/simular-ataque.ps1)

Os logs de `scripts/logs-inc-001/` contam a história de 18/11/2025 (com
`maria.devops` e o IP `203.0.113.10`). Já o `simular-ataque.ps1`, rodado pelo
instrutor antes da aula, deixa rastros **reais** na conta de treinamento, com a
data do dia. O aluno deve encontrá-los nos arquivos originais do trail (Fase 3.4)
e não confundir as duas camadas.

| Ordem | Evento | Quem | Resultado | Onde aparece |
|---|---|---|---|---|
| 1 | `CreateAccessKey` para `svc-backup-prod` | perfil do instrutor | ok | Event history e trail |
| 2 | `GetCallerIdentity` | `svc-backup-prod` | ok | Event history e trail |
| 3 | `ListBuckets` | `svc-backup-prod` | ok | Event history e trail |
| 4 | `ListUsers`, `DescribeInstances`, `ListAttachedUserPolicies` | `svc-backup-prod` | `AccessDenied` | Event history e trail |
| 5 | `GetObject` (3 objetos) no bucket de dados | `svc-backup-prod` | ok | **só no trail** (evento de dados) |
| 6 | `PutObject` em `memoria/limpeza.txt` no bucket de evidências | `svc-backup-prod` | `AccessDenied` | **só no trail** (evento de dados) |

**Pontos de correção:**
- O `sourceIPAddress` é o IP público da máquina do instrutor, que faz o papel
  do atacante. Anote esse IP antes da aula para conferir as respostas.
- Quem buscou a exfiltração só no Event history (Fase 3.3) não acha os
  `GetObject`. É a lição central da Fase 3.4: eventos de dados exigem o trail.
- A sequência de `AccessDenied` logo depois de uma chave nova é o padrão clássico
  de reconhecimento com credencial roubada.
- O `PutObject` negado mostra o valor do papel mínimo e do Object Lock: o
  atacante tentou mexer na prova e não conseguiu.
- `iam-access-key-last-used-<id>.json` (coletado pelo 04-coleta-nuvem) deve
  mostrar a chave usada no serviço `s3`, na região do lab.
- O `cloudtrail-validate-logs.txt` só valida arquivos depois do primeiro digest
  (até 1 hora após o `apply`). Rode o `simular-ataque.ps1` com antecedência.
