# ----------------------------- AMIs ------------------------------------------

# Ubuntu 22.04 (Canonical)
data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]
  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"]
  }
}

# Windows Server 2022 (Amazon), só consultada se a vítima Windows estiver ligada
data "aws_ami" "windows" {
  count       = var.enable_windows_victim ? 1 : 0
  most_recent = true
  owners      = ["amazon"]
  filter {
    name   = "name"
    values = ["Windows_Server-2022-English-Full-Base-*"]
  }
}

# ----------------------------- Instâncias ------------------------------------
# IMDSv2 obrigatório nas três: é o padrão recomendado e evita que o lab ensine
# uma configuração que o próprio relatório pericial apontaria como fraqueza.

resource "aws_instance" "victim" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.instance_type_victim
  subnet_id              = aws_subnet.lab.id
  iam_instance_profile   = aws_iam_instance_profile.victim.name
  vpc_security_group_ids = [aws_security_group.victim_initial.id]
  user_data              = file("${path.module}/../scripts/userdata-victim.sh")

  # Proteção contra terminação: começa ligada; aluno desabilita na contenção.
  # O destruir-lab.ps1 desliga antes do destroy, então o destroy não trava mais.
  disable_api_termination = var.victim_termination_protection

  metadata_options {
    http_tokens = "required"
  }

  root_block_device {
    volume_size = 12
    volume_type = "gp3"
  }
  tags = { Name = "victim-web-${var.case_id}", Role = "victim" }

  # Mudar o user-data faria o Terraform parar e religar a vítima, apagando a
  # memória (a evidência mais volátil). Depois de criada, ele é ignorado.
  lifecycle {
    ignore_changes = [user_data]
  }

  depends_on = [aws_route_table_association.lab]
}

resource "aws_instance" "victim_windows" {
  count                  = var.enable_windows_victim ? 1 : 0
  ami                    = data.aws_ami.windows[0].id
  instance_type          = var.instance_type_windows
  subnet_id              = aws_subnet.lab.id
  iam_instance_profile   = aws_iam_instance_profile.victim.name
  vpc_security_group_ids = [aws_security_group.victim_initial.id]
  user_data              = file("${path.module}/../scripts/userdata-victim-windows.ps1")

  disable_api_termination = var.victim_termination_protection

  metadata_options {
    http_tokens = "required"
  }

  root_block_device {
    volume_size = 30 # mínimo da AMI Windows
    volume_type = "gp3"
  }
  tags = { Name = "victim-win-${var.case_id}", Role = "victim" }

  lifecycle {
    ignore_changes = [user_data]
  }

  depends_on = [aws_route_table_association.lab]
}

resource "aws_instance" "forensic" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.instance_type_forensic
  subnet_id              = aws_subnet.lab.id # mesma AZ da vítima
  iam_instance_profile   = aws_iam_instance_profile.forensic.name
  vpc_security_group_ids = [aws_security_group.forensic.id]
  user_data              = file("${path.module}/../scripts/userdata-forensic.sh")

  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 2 # contêineres (Plaso) ainda alcançam o IMDS
  }

  root_block_device {
    volume_size = 20 # 12 (vítima) + 20 (forense) = 32 GB, perto do free tier (30 GB gp3/mês)
    volume_type = "gp3"
  }
  tags = { Name = "forensic-ws-${var.case_id}", Role = "forensic" }

  depends_on = [aws_route_table_association.lab]
}
