# Roteiro de Laboratório — Forense Digital em Nuvem (AWS)
### Caso INC-001 — Comprometimento de servidor web em EC2

> **Cenário:** uma instância EC2 que hospeda uma aplicação web foi comprometida.
> O atacante deixou uma webshell, persistência (cron/systemd), um falso minerador
> e criou uma chave de acesso IAM na conta. Você é o perito/respondedor.
> Percorra as 5 fases preservando a evidência e produza o relatório ao final.
>
> *Todos os artefatos do laboratório são inertes e marcados como `LAB-ARTIFACT`.*

**Antes de começar, anote (saídas do `terraform apply`):**

| Recurso | Valor |
|---|---|
| ID da instância vítima | `i-________` |
| ID da estação forense | `i-________` |
| Bucket de evidências | `lab-forense-evidencias-...` |
| Availability Zone | `sa-east-1_` |
| SG de quarentena | `sg-________` |

Defina variáveis para facilitar os comandos:

```bash
export CASE=INC-001
export VICTIM=i-XXXXXXXX
export FORENSIC=i-YYYYYYYY
export EVID=s3://lab-forense-evidencias-...
export QSG=sg-ZZZZZZZZ
export AZ=sa-east-1a
```

---

## Fase 1 — Identificação (30 min)

**Objetivo:** confirmar o incidente e delimitar o escopo.

1. Verifique os *findings* do GuardDuty (Console → GuardDuty → Findings) ou:

```bash
DET=$(aws guardduty list-detectors --query 'DetectorIds[0]' --output text)
aws guardduty list-findings --detector-id "$DET"
```

2. Procure no CloudTrail por atividade anômala recente — em especial a criação
de usuário IAM (vetor de persistência):

```bash
aws cloudtrail lookup-events \
  --lookup-attributes AttributeKey=EventName,AttributeValue=CreateUser \
  --query 'Events[].{Time:EventTime,User:Username,Event:EventName}' --output table
```

3. **Registre** no documento de caso: qual instância, qual conta, e a janela de
tempo estimada do incidente. Esse é o início da sua linha do tempo.

> **Discussão:** o que o GuardDuty consegue ver e o que ele *não* vê? Por que o
> CloudTrail é insubstituível para reconstruir ações na conta?

---

## Fase 2 — Contenção preservando evidência (30 min)

**Objetivo:** parar o dano **sem destruir** memória nem disco. A ordem importa.

> ⚠️ **NÃO desligue a instância.** Desligar = perder a memória RAM (evidência volátil).

1. Aplique o Security Group de **quarentena** (corta o beacon e o minerador, mas
mantém SSM e S3 vivos pela porta 443):

```bash
aws ec2 modify-instance-attribute --instance-id "$VICTIM" --groups "$QSG"
```

2. Aplique tags de quarentena e desabilite a proteção contra terminação (para
poder gerenciar o ciclo de vida durante a perícia — mas **não termine**):

```bash
aws ec2 create-tags --resources "$VICTIM" \
  --tags Key=Status,Value=quarentena Key=Case,Value=$CASE
aws ec2 modify-instance-attribute --instance-id "$VICTIM" --no-disable-api-termination
```

3. Se a vítima estivesse atrás de um balanceador/Auto Scaling, você a removeria
do *target group* / *ASG* aqui (no nosso lab ela é standalone — apenas registre
que faria isso).

> **Discussão:** a tensão entre **conter** (parar o dano agora) e **preservar**
> (manter a evidência viva). Por que a quarentena via SG é melhor que `stop`?

---

## Fase 3 — Aquisição (2h)

**Objetivo:** coletar disco, memória e logs com integridade comprovável.

### 3.1 — Memória (faça PRIMEIRO; é a evidência mais volátil)

Abra uma sessão SSM na vítima e capture com AVML (pré-instalado):

```bash
aws ssm start-session --target $VICTIM
# Já dentro da vítima:
sudo avml acquire /tmp/mem-$CASE.lime   # a partir da v0.21 o AVML exige o subcomando acquire
sha256sum /tmp/mem-$CASE.lime | tee /tmp/mem-$CASE.sha256
aws s3 cp /tmp/mem-$CASE.lime   $EVID/memoria/mem-$CASE.lime
aws s3 cp /tmp/mem-$CASE.sha256 $EVID/memoria/mem-$CASE.sha256
exit
```

> A vítima só consegue **gravar** no prefixo `memoria/` do bucket: não lista, não
> lê e não apaga. O bucket tem **Object Lock**: uma segunda gravação com o mesmo
> nome vira nova versão, e a primeira continua intacta. Confira:
> `aws s3api list-object-versions --bucket <bucket> --prefix memoria/`

> Por que memória antes de tudo? A quarentena (egress 443) mantém o S3 acessível,
> mas qualquer ação no SO altera a RAM. Capture cedo.

### 3.2 — Disco (snapshot EBS → volume-cópia → estação forense)

```bash
# Volume raiz da vítima
VOL=$(aws ec2 describe-instances --instance-ids $VICTIM \
  --query 'Reservations[].Instances[].BlockDeviceMappings[].Ebs.VolumeId' --output text)

# Snapshot forense
SNAP=$(aws ec2 create-snapshot --volume-id $VOL \
  --description "Forensic $CASE" \
  --tag-specifications "ResourceType=snapshot,Tags=[{Key=Case,Value=$CASE}]" \
  --query SnapshotId --output text)
aws ec2 wait snapshot-completed --snapshot-ids $SNAP

# Volume-cópia na MESMA AZ da estação forense
COPY=$(aws ec2 create-volume --snapshot-id $SNAP --availability-zone $AZ \
  --volume-type gp3 \
  --tag-specifications "ResourceType=volume,Tags=[{Key=Case,Value=$CASE}]" \
  --query VolumeId --output text)
aws ec2 wait volume-available --volume-ids $COPY

# Anexa o volume-cópia à estação forense
aws ec2 attach-volume --volume-id $COPY --instance-id $FORENSIC --device /dev/sdf
```

Na **estação forense** (via SSM), gere a imagem `.raw`, calcule o hash e monte
**somente leitura**:

```bash
aws ssm start-session --target $FORENSIC
sudo -i
lsblk          # em instâncias Nitro o volume aparece como /dev/nvme1n1 (não /dev/sdf)

DEV=/dev/nvme1n1     # ajuste conforme o lsblk
dd if=$DEV of=/mnt/forensics/INC-001.raw bs=4M status=progress
sha256sum /mnt/forensics/INC-001.raw | tee /mnt/forensics/INC-001.raw.sha256

# Monta a IMAGEM (não o device) em modo somente leitura, sem recuperar journal
losetup -fP /mnt/forensics/INC-001.raw
losetup -a                      # descubra o /dev/loopN
mkdir -p /mnt/evidence
mount -o ro,noload /dev/loop0p1 /mnt/evidence   # ajuste loop/partição
ls -la /mnt/evidence
```

### 3.3 — Logs de nuvem

```bash
# CloudTrail dos últimos eventos relevantes
aws cloudtrail lookup-events --max-results 50 \
  --query 'Events[].{Time:EventTime,User:Username,Event:EventName}' \
  --output json > cloudtrail-$CASE.json

# VPC Flow Logs (CloudWatch Logs Insights): procure o IP de C2 203.0.113.10
# Console → CloudWatch → Logs Insights → grupo /lab-forense/INC-001/vpc-flow-logs
#   fields @timestamp, srcAddr, dstAddr, dstPort, action
#   | filter dstAddr = "203.0.113.10" or srcAddr = "203.0.113.10"

aws s3 cp cloudtrail-$CASE.json $EVID/logs/cloudtrail-$CASE.json
```

### 3.4: Plano de controle da nuvem (CloudTrail original, IAM, EC2)

O Event history do 3.3 é cômodo, mas **não traz eventos de dados** (quem leu qual
arquivo do S3) e só guarda 90 dias. A prova forte são os **arquivos originais**
do trail, que vêm com *digests* assinados pela AWS a cada hora:

```bash
# Da máquina de controle, na raiz do repositório:
./coleta/linux/04-coleta-nuvem.sh          # ou .\coleta\windows\04-coleta-nuvem.ps1
```

O script baixa os arquivos do trail, roda `aws cloudtrail validate-logs`, salva o
relatório de credenciais do IAM, as chaves do `svc-backup-prod` com último uso, o
estado das instâncias, security groups, volumes e snapshots, e sobe tudo para
`$EVID/nuvem/<timestamp>/` com um `MANIFESTO.sha256`.

> **Discussão:** o que o `validate-logs` prova e o que ele não prova? (Prova que
> os arquivos entregues não foram alterados nem apagados depois da entrega. Não
> prova que o evento em si foi legítimo, nem cobre o que aconteceu antes de o
> trail existir.)

### 3.5 — Cadeia de custódia

Preencha uma tabela para **cada** artefato coletado:

| Item | Origem | Coletado por | Data/hora | Hash SHA-256 | Local de guarda |
|---|---|---|---|---|---|
| mem-INC-001.lime | vítima (RAM) | _____ | _____ | _____ | bucket evidências |
| INC-001.raw | snapshot EBS | _____ | _____ | _____ | estação forense + S3 |
| cloudtrail-INC-001.json | CloudTrail | _____ | _____ | _____ | bucket evidências |
| MANIFESTO.sha256 (nuvem/) | CloudTrail original, IAM, EC2 | _____ | _____ | _____ | bucket evidências |

> **Discussão:** o snapshot é admissível como prova? O que garante que a cópia
> não foi alterada? (hash + Object Lock e versionamento do bucket + registro de custódia)

---

## Fase 4 — Análise (1h30)

**Objetivo:** reconstruir o que aconteceu, correlacionando disco, memória e logs.

### 4.1 — Disco (Sleuth Kit + busca dirigida)

```bash
cd /mnt/evidence

# Artefatos suspeitos plantados — encontre-os:
find . -name "*.php" -path "*uploads*"          # a webshell
cat var/www/html/uploads/wp-conf.php            # blob base64

# Decodifique o payload da "webshell" (metodologia de análise):
grep base64_decode var/www/html/uploads/wp-conf.php
echo 'ZWNobyAiTEFCIEFSVElGQUNU...' | base64 -d   # use o blob real do arquivo

# Persistência
cat etc/cron.d/apache-update
cat etc/systemd/system/sys-health.service
cat home/ubuntu/.ssh/authorized_keys
ls -la usr/local/bin/.kdevtmpfsi etc/.miner.conf

# História do atacante (bash_history) e logs do "exploit"
cat root/.bash_history
tail var/log/apache2/access.log
```

Gere uma linha do tempo do sistema de arquivos com o Sleuth Kit:

```bash
fls -r -m / /dev/loop0p1 > /cases/bodyfile
mactime -b /cases/bodyfile -d > /cases/fs-timeline.csv
```

### 4.2 — Memória (Volatility 3)

```bash
cd /cases
aws s3 cp $EVID/memoria/mem-$CASE.lime .

vol -f mem-$CASE.lime banners.Banners          # identifica o kernel (p/ símbolos)
vol -f mem-$CASE.lime linux.pslist.PsList       # processos
vol -f mem-$CASE.lime linux.pstree.PsTree       # árvore (quem lançou o minerador?)
vol -f mem-$CASE.lime linux.bash.Bash           # history recuperado da RAM
vol -f mem-$CASE.lime linux.lsof.Lsof           # arquivos/sockets abertos
```

> Se o Volatility não reconhecer o kernel, veja `/root/LEIA-volatility-simbolos.txt`
> na estação forense (gerar ISF com dwarf2json).

### 4.3 — Logs de nuvem e IAM

```bash
# Quem criou a persistência IAM e quando?
jq '.[] | select(.Event=="CreateUser" or .Event=="CreateAccessKey")' cloudtrail-$CASE.json

aws iam list-users --query "Users[?starts_with(UserName,'svc-backup')]"
aws iam list-access-keys --user-name svc-backup-prod
```

Agora a exfiltração, que só aparece nos **eventos de dados** dos arquivos originais
do trail (coletados no 3.4):

```bash
cd ~/forense/$CASE/nuvem/<timestamp>/cloudtrail-original
# Tudo o que a chave do svc-backup-prod fez, em ordem
zcat $(find . -name '*.json.gz' -path '*CloudTrail/*') \
  | jq -r '.Records[] | select(.userIdentity.userName=="svc-backup-prod")
           | [.eventTime, .eventName, .sourceIPAddress, (.errorCode // "ok"),
              (.requestParameters.key // "")] | @tsv' | sort
```

**Esperado:** `CreateAccessKey` (feito por um administrador), depois, com a chave
nova: `GetCallerIdentity`, `ListBuckets`, `ListUsers` e `DescribeInstances` com
`AccessDenied`, vários `GetObject` no bucket de dados e um `PutObject` negado no
bucket de evidências.

Correlacione: o IP `203.0.113.10` aparece nos logs do Apache (exploit), no cron
(beacon) e nos VPC Flow Logs (rede). Amarre a atividade no SO com a atividade na
conta AWS.

### 4.4 — Linha do tempo consolidada (Plaso)

```bash
docker run -v /mnt/evidence:/data -v /cases:/out log2timeline/plaso \
  log2timeline.py --storage-file /out/INC-001.plaso /data
docker run -v /cases:/out log2timeline/plaso \
  psort.py -o l2tcsv -w /out/super-timeline.csv /out/INC-001.plaso
```

---

## Fase 5 — Relatório e fechamento (30 min)

Produza o **relatório pericial** contendo:

1. **Sumário executivo** — o que aconteceu, em uma página.
2. **Metodologia** — como cada evidência foi coletada (ferramentas e ordem).
3. **Cadeia de custódia** — a tabela da Fase 3.5.
4. **Linha do tempo** — do primeiro acesso (logs Apache) à persistência IAM.
5. **IOCs** — IP `203.0.113.10`, arquivo `wp-conf.php`, processo `.kdevtmpfsi`,
   serviço `sys-health.service`, usuário IAM `svc-backup-prod`.
6. **Conclusões e recomendações** — inclusive *forensic readiness* (logging
   habilitado **antes** do incidente).

> **Discussão final:** o que mudaria em Azure (Activity Log/Defender) ou GCP
> (Cloud Audit Logs)? Que evidências teriam sido perdidas se a instância tivesse
> sido desligada na contenção?

---

## Checklist do aluno

- [ ] Incidente confirmado e escopo delimitado (Fase 1)
- [ ] Instância em quarentena, **sem desligar** (Fase 2)
- [ ] Memória capturada e com hash (Fase 3.1)
- [ ] Snapshot → volume-cópia → imagem `.raw` com hash, montada RO (Fase 3.2)
- [ ] Logs de nuvem exportados (Fase 3.3)
- [ ] CloudTrail original coletado e validado com `validate-logs` (Fase 3.4)
- [ ] Cadeia de custódia preenchida (Fase 3.5)
- [ ] Webshell, persistência e minerador identificados no disco (Fase 4.1)
- [ ] Processos maliciosos confirmados na memória (Fase 4.2)
- [ ] Autoria e persistência IAM rastreadas no CloudTrail (Fase 4.3)
- [ ] Exfiltração do bucket de dados comprovada por eventos de dados (Fase 4.3)
- [ ] Linha do tempo consolidada (Fase 4.4)
- [ ] Relatório pericial entregue (Fase 5)

---

## Apêndice: vítima Windows (opcional)

Com `enable_windows_victim = true`, o lab cria também uma vítima Windows Server
2022 com artefatos inertes: conta local `svc-backup` no grupo Administrators,
chave Run `SysHealth`, tarefa agendada que faz beacon para `203.0.113.10`, um
comando `-EncodedCommand`, arquivo com extensão dupla em
`C:\Users\Public\Downloads` e auditoria já ligada (4688 com linha de comando,
4720, 4732, 4698 e 4104).

Coleta de memória via SSM (o WinPmem fica em `C:\Tools`; use o caminho completo do AWS CLI, porque o agente SSM pode ter subido antes da instalação e não enxergar o PATH novo):

```bash
WIN=$(terraform -chdir=labs/aws/terraform output -raw victim_windows_instance_id)
aws ssm send-command --instance-ids "$WIN" --document-name AWS-RunPowerShellScript \
  --parameters '{"commands":[
    "C:\\Tools\\winpmem_mini_x64.exe C:\\Windows\\Temp\\mem.raw",
    "(Get-FileHash C:\\Windows\\Temp\\mem.raw -Algorithm SHA256).Hash",
    "& \"C:\\Program Files\\Amazon\\AWSCLIV2\\aws.exe\" s3 cp C:\\Windows\\Temp\\mem.raw s3://<bucket>/memoria/mem-win-INC-001.raw --region <regiao>"
  ]}'
```

Exporte os logs de evento com `wevtutil epl Security C:\Windows\Temp\Security.evtx`
(e `Microsoft-Windows-PowerShell/Operational`, `Microsoft-Windows-TaskScheduler/Operational`)
e siga a mesma lógica de hash e custódia da vítima Linux.
