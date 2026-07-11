# Plano de Aula — Forense Digital: Coleta e Análise em Ambiente de Nuvem (AWS)

## 1. Identificação

| Item | Descrição |
|---|---|
| **Disciplina/Módulo** | Forense Digital — Coleta e Análise em Cloud |
| **Carga horária** | 10 horas (4h teóricas + 6h práticas) |
| **Provedor-alvo** | Amazon Web Services (AWS) — conta real |
| **Modalidade** | Presencial / laboratório com acesso à nuvem |
| **Público-alvo** | Analistas de segurança, peritos, estudantes de SI/forense |
| **Pré-requisitos** | Linux básico (linha de comando), redes (TCP/IP), conceitos de SO, noções de segurança da informação |

## 2. Objetivos de aprendizagem

Ao final da aula, o aluno deverá ser capaz de:

1. Explicar como os modelos de serviço (IaaS/PaaS/SaaS) e o modelo de responsabilidade compartilhada determinam o que é coletável em nuvem.
2. Identificar e mapear as fontes de evidência em uma conta AWS.
3. Conduzir a contenção de um recurso comprometido **preservando** a evidência (memória e disco).
4. Realizar aquisição forense de disco (snapshot EBS) e de memória (LiME/Volatility) em instâncias EC2.
5. Coletar e correlacionar logs de nuvem (CloudTrail, VPC Flow Logs, GuardDuty).
6. Analisar artefatos de disco, memória e logs para reconstruir a linha do tempo do incidente.
7. Produzir um relatório pericial com cadeia de custódia, IOCs e conclusões.

## 3. Ementa

Fundamentos de computação em nuvem aplicados à forense. Desafios específicos da forense em cloud. Frameworks e aspectos legais (ISO 27037/27041/27042/27043, NIST SP 800-86, NIST IR 8006, LGPD, cadeia de custódia no CPP). Fontes de evidência em AWS. Ciclo DFIR aplicado à nuvem: identificação, contenção, aquisição, análise e relatório. Laboratório prático de investigação de comprometimento de servidor em EC2.

---

## 4. Cronograma detalhado (10h)

### Bloco 1 — Teoria (4h)

| Tempo | Conteúdo | Atividade |
|---|---|---|
| 0:00–1:00 | **M1 — Fundamentos de nuvem para forense** | Exposição + discussão |
| 1:00–2:00 | **M2 — Desafios específicos da forense em nuvem** | Exposição + estudo de caso curto |
| 2:00–2:15 | *Intervalo* | — |
| 2:15–3:15 | **M3 — Frameworks e legislação** | Exposição + debate (admissibilidade) |
| 3:15–4:00 | **M4 — Fontes de evidência na AWS** | Exposição + tour no console AWS |

### Bloco 2 — Prática (6h)

| Tempo | Fase | Atividade |
|---|---|---|
| 4:00–4:30 | **Setup do laboratório** | Acesso à conta, deploy do cenário |
| 4:30–5:00 | **Fase 1 — Identificação** | Validar o incidente (GuardDuty/CloudTrail) |
| 5:00–5:30 | **Fase 2 — Contenção preservando evidência** | Isolar instância, snapshot inicial |
| 5:30–5:45 | *Intervalo* | — |
| 5:45–7:45 | **Fase 3 — Aquisição** | Disco (EBS), memória (LiME), logs |
| 7:45–8:00 | *Intervalo* | — |
| 8:00–9:30 | **Fase 4 — Análise** | Disco, memória, logs, IAM |
| 9:30–10:00 | **Fase 5 — Relatório e fechamento** | Relatório pericial + discussão final |

---

## 5. Conteúdo teórico (detalhamento)

### Módulo 1 — Fundamentos de nuvem para forense (1h)
- Modelos de serviço (IaaS/PaaS/SaaS) e como cada um restringe o acesso do perito.
- Modelo de responsabilidade compartilhada da AWS: o que é do provedor (hipervisor, hardware) e o que é do cliente (SO, dados, configuração). Isso define a fronteira técnica e legal da coleta.
- Multi-tenancy, virtualização e a impossibilidade de "apreender o servidor".

### Módulo 2 — Desafios específicos da forense em nuvem (1h)
- **Volatilidade e elasticidade:** autoscaling e terminação de instâncias destroem evidência; necessidade de agir rápido e preservar antes de conter de forma destrutiva.
- **Sem acesso físico:** toda aquisição é lógica/via API ou de dentro do SO convidado.
- **Localização e jurisdição dos dados:** região AWS, soberania de dados, implicações legais.
- **Dependência do provedor:** o que só existe nos logs da AWS (ex.: chamadas de API).
- **Cadeia de custódia** em ambiente que o investigador não controla fisicamente.
- *Estudo de caso curto:* discussão de um incidente real ou hipotético para fixar os desafios.

### Módulo 3 — Frameworks e legislação (1h)
- **ISO/IEC 27037** — identificação, coleta e preservação de evidência digital.
- **ISO/IEC 27041/27042/27043** — garantia, análise e processos de investigação.
- **NIST SP 800-86** — integração da forense à resposta a incidentes.
- **NIST IR 8006** — desafios da forense em computação em nuvem.
- **Guias do provedor** — AWS Security Incident Response Guide.
- **Brasil:** LGPD (tratamento de dados na coleta), cadeia de custódia (CPP, arts. 158-A a 158-F), admissibilidade da prova digital. Debate: integridade e rastreabilidade do snapshot como prova.

### Módulo 4 — Fontes de evidência na AWS (1h)
Tour guiado no console mapeando cada fonte:
- **CloudTrail** — registro de chamadas de API (quem fez o quê, quando, de onde).
- **VPC Flow Logs** — tráfego de rede entre interfaces.
- **GuardDuty** — detecção gerenciada de ameaças (findings).
- **CloudWatch Logs** — logs de aplicação/sistema.
- **Logs de serviço** — ALB, S3 access logs, WAF.
- **EBS Snapshots** — imagem forense de disco.
- **Memória** — aquisição de dentro da instância (não há acesso ao hipervisor).
- **IAM** — usuários, chaves, roles e políticas (vetor comum de persistência).
- *Comparação rápida:* equivalentes em Azure (Activity Log, Monitor, Defender) e GCP (Cloud Audit Logs) para contexto.

---

## 6. Conteúdo prático — Cenário "Comprometimento de servidor web em EC2"

**Narrativa:** uma instância EC2 hospeda uma aplicação web exposta à internet. Um atacante explora o serviço, instala uma webshell, cria persistência (cron/systemd), executa um minerador de criptomoeda e cria uma chave de acesso IAM para manter acesso à conta. O aluno assume o papel de perito/respondedor e percorre o ciclo DFIR completo.

### Fase 1 — Identificação (30 min)
- Revisar finding do GuardDuty e/ou anomalia no CloudTrail.
- Confirmar o incidente e delimitar o escopo (qual instância, qual conta, qual janela de tempo).

### Fase 2 — Contenção preservando evidência (30 min)
- Substituir o security group por um de **quarentena** (sem desligar a instância — para não perder a memória).
- Remover a instância do Auto Scaling Group e do balanceador.
- Desabilitar a proteção contra terminação acidental e aplicar *tags* de quarentena.
- **Snapshot inicial do volume EBS** antes de qualquer ação adicional.
- Discussão: a tensão entre conter (parar o dano) e preservar (manter a evidência viva).

### Fase 3 — Aquisição (2h)
1. **Disco:** criar snapshot do volume EBS → criar volume a partir do snapshot na mesma AZ → anexar a uma **estação forense** (EC2 isolada) como volume secundário → montar **somente leitura**.
2. **Memória:** capturar via SSM Session Manager usando **LiME** (Linux Memory Extractor) ou margaritashotgun; transferir o dump para bucket S3 de evidências.
3. **Logs:** exportar CloudTrail, VPC Flow Logs e findings do GuardDuty para o bucket de evidências.
4. **Integridade:** calcular hash (SHA-256) de cada artefato e registrar na **planilha de cadeia de custódia** (quem, o quê, quando, hash).

### Fase 4 — Análise (1h30)
- **Disco:** Autopsy / The Sleuth Kit sobre o volume montado — localizar a webshell, arquivos modificados, persistência (cron, systemd, `authorized_keys`), histórico de comandos.
- **Memória:** Volatility 3 — processos maliciosos, conexões de rede ativas, binários injetados.
- **Linha do tempo:** Plaso/log2timeline para consolidar artefatos do disco em um super-timeline.
- **Logs de nuvem:** analisar CloudTrail (autoria das ações na conta) e correlacionar IPs com VPC Flow Logs; identificar o usuário/chave IAM criados pelo atacante.
- **Correlação:** amarrar a atividade no SO com a atividade na conta AWS para reconstruir a invasão.

### Fase 5 — Relatório e fechamento (30 min)
- Produzir relatório pericial: sumário, metodologia, cadeia de custódia, linha do tempo, IOCs e conclusões.
- Discussão final: o que mudaria em Azure/GCP, lições de *forensic readiness* (logging habilitado antes do incidente).

---

## 7. Recursos necessários

### Infraestrutura AWS
- Conta(s) AWS dedicada(s) a treinamento — idealmente contas separadas via AWS Organizations, ou usuários IAM com permissões escopadas por aluno/grupo.
- **Região sugerida:** `sa-east-1` (São Paulo) para latência, ou `us-east-1` para menor custo.
- Serviços usados: EC2, EBS, S3, IAM, CloudTrail, VPC Flow Logs, GuardDuty, Systems Manager (SSM).

### Controle de custo (importante para conta real)
- Usar instâncias pequenas (`t3.micro`/`t3.small`); a estação forense pode precisar de `t3.medium` por um período curto (Autopsy/Volatility).
- Configurar **AWS Budgets com alertas** antes da aula.
- **Checklist de limpeza ao final:** terminar instâncias, apagar volumes e snapshots, esvaziar/excluir buckets de evidência, remover usuários IAM de teste, desabilitar GuardDuty se não for usar mais.

### Ferramentas (estação forense)
- AWS CLI
- LiME + Volatility 3 (memória)
- Autopsy / The Sleuth Kit (disco)
- Plaso / log2timeline (timeline)
- (Opcional) Velociraptor para coleta ao vivo

### Provisionamento do cenário
- Scripts de deploy (Terraform ou CloudFormation) que sobem o ambiente vulnerável **e** simulam o ataque, gerando os mesmos artefatos para todos os alunos — garante reprodutibilidade e fácil reset entre turmas.

## 8. Metodologia
Aula expositiva dialogada na teoria, com tour ao vivo no console AWS no Módulo 4. Na prática, aprendizagem baseada em problema: os alunos investigam o cenário em duplas/trios, com o instrutor atuando como facilitador e provocando decisões (conter agora? preservar primeiro?).

## 9. Avaliação
- **Formativa:** participação na discussão de contenção × preservação e nas decisões durante o lab.
- **Somativa:** entrega do **relatório pericial** ao final, avaliado por: correção técnica da aquisição, integridade da cadeia de custódia, qualidade da linha do tempo e clareza das conclusões.

## 10. Referências
- ISO/IEC 27037, 27041, 27042, 27043.
- NIST SP 800-86 — *Guide to Integrating Forensic Techniques into Incident Response*.
- NIST IR 8006 — *Cloud Computing Forensic Science Challenges*.
- AWS — *Security Incident Response Guide* (whitepaper).
- Brasil — Lei nº 13.709/2018 (LGPD); CPP, arts. 158-A a 158-F (cadeia de custódia).
- Documentação Volatility 3, The Sleuth Kit/Autopsy, Plaso.

---

## Anexo — Arquitetura do laboratório (resumo)

```
[Internet] --> [EC2 vulnerável (comprometida)] --EBS--> [Snapshot] --> [Volume cópia]
                       |                                                     |
                  [Memória via SSM/LiME] ----------------------> [Estação Forense EC2 (isolada)]
                       |                                                     |
        [CloudTrail / VPC Flow Logs / GuardDuty] --------> [Bucket S3 de Evidências (hash + custódia)]
```
