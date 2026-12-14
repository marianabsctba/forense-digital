#!/bin/bash
# =============================================================================
# userdata-forensic.sh  —  prepara a estação forense (Ubuntu 22.04)
# Instala as ferramentas de análise usadas no laboratório.
# =============================================================================
set -x
exec > /var/log/forensic-setup.log 2>&1

export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y \
  sleuthkit \
  python3-pip python3-venv \
  unzip git curl jq \
  docker.io

systemctl enable --now docker

# AWS CLI v2 (o pacote awscli do apt no 22.04 é a versão 1, antiga)
curl -sL -o /tmp/awscliv2.zip https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip \
  && unzip -q /tmp/awscliv2.zip -d /tmp && /tmp/aws/install \
  && rm -rf /tmp/aws /tmp/awscliv2.zip || echo "AWS CLI: instale manualmente durante o lab"

# Swap de 2 GB: no t3.micro (1 GB) o Plaso e o Volatility morrem por falta de memória
fallocate -l 2G /swapfile && chmod 600 /swapfile
mkswap /swapfile && swapon /swapfile
echo '/swapfile none swap sw 0 0' >> /etc/fstab

# Volatility 3 (análise de memória)
python3 -m pip install --upgrade pip
python3 -m pip install volatility3

# Plaso/log2timeline via Docker (evita inferno de dependências)
docker pull log2timeline/plaso || echo "Plaso: rode 'docker pull log2timeline/plaso' no lab"

# Diretórios de trabalho da perícia
mkdir -p /mnt/forensics /cases
chmod 777 /mnt/forensics /cases

# Dica para símbolos do Volatility (kernels de nuvem geralmente exigem ISF):
cat > /root/LEIA-volatility-simbolos.txt <<'TXT'
Se o Volatility 3 nao reconhecer o kernel do dump (.lime):
1) Identifique o banner:   vol -f dump.lime banners.Banners
2) Gere a tabela de simbolos (ISF) a partir dos simbolos de debug do kernel
   da VITIMA usando dwarf2json (https://github.com/volatilityfoundation/dwarf2json)
   e copie o .json para ~/.local/lib/python*/site-packages/volatility3/symbols/linux/
Alternativa: usar uma distro/kernel com ISF ja disponivel pela comunidade.
TXT

echo "FORENSIC SETUP CONCLUIDO em $(date)" >> /var/log/forensic-setup.log
