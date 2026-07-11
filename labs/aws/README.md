# Kit de Laboratório — Forense Digital em Nuvem (AWS)

Provisiona o cenário de "comprometimento de servidor web em EC2" para o laboratório
prático da aula. Todos os artefatos de ataque são **inertes e marcados como LAB**.

## Conteúdo

```
lab-forense-aws/
├── README.md                       (este arquivo)
├── roteiro-lab-forense-aws.md      (roteiro passo a passo da aula)
├── terraform/
│   └── main.tf                     (infraestrutura)
└── scripts/
    ├── userdata-victim.sh          (planta os artefatos na vítima)
    └── userdata-forensic.sh        (prepara a estação forense)
```

## Pré-requisitos

- Conta AWS de **treinamento** (não use produção).
- Terraform >= 1.4 e AWS CLI configurados na máquina do instrutor.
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

## Acesso às instâncias

Sem SSH aberto: o acesso é via **SSM Session Manager** (Console → Systems Manager
→ Session Manager → Start session) ou:

```bash
aws ssm start-session --target i-XXXXXXXX
```

## Reset entre turmas

```bash
terraform destroy -var="lab_cidr=.../32"
terraform apply   -var="lab_cidr=.../32"   # ambiente novinho
```

## ⚠️ Limpeza ao final (obrigatório)

```bash
terraform destroy -var="lab_cidr=SEU.IP/32"
```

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
