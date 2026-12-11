#!/bin/bash
# =============================================================================
# user_data.sh - arranque de la instancia EC2 andysmotors-eft (Amazon Linux 2023)
# -----------------------------------------------------------------------------
# Lo ejecuta cloud-init UNA vez, como root, al crear la instancia. Deja todo
# funcionando sin entrar por SSH:
#   1. Docker + Compose + Git + CloudWatch Agent
#   2. Entorno del caso Andys Motors (repo del docente, Manual 1, perfil "todo")
#   3. Stack de monitoreo de este repositorio (Prometheus, node_exporter, Grafana),
#      descargado desde S3 (lo deja ahi desplegar.sh)
#   4. CloudWatch Agent con la configuracion de cloudwatch/
#   5. Puente Prometheus -> CloudWatch como servicio systemd
# Bitacora del arranque: /var/log/andysmotors-eft-bootstrap.log
# =============================================================================
set -euo pipefail
exec > >(tee -a /var/log/andysmotors-eft-bootstrap.log) 2>&1
echo "=== Inicio bootstrap: $(date -Is) ==="

# desplegar.sh reemplaza __BUCKET__ por el bucket S3 donde dejo este repositorio
# empaquetado (asi la instancia recibe exactamente la version que se desplego).
BUCKET="__BUCKET__"
REPO_CASO="https://github.com/asanchezo-duoc/ADY1103-Activities.git"
HOME_DIR=/home/ec2-user

# --- 1. Paquetes ------------------------------------------------------------
dnf install -y docker git amazon-cloudwatch-agent python3-boto3
systemctl enable --now docker
usermod -aG docker ec2-user
# Amazon Linux 2023 no trae el plugin de Compose: binario oficial (igual que el Manual 1)
mkdir -p /usr/local/lib/docker/cli-plugins
curl -fsSL https://github.com/docker/compose/releases/download/v2.29.7/docker-compose-linux-x86_64 \
  -o /usr/local/lib/docker/cli-plugins/docker-compose
chmod +x /usr/local/lib/docker/cli-plugins/docker-compose

# --- 2. Entorno del caso (repositorio del docente) ---------------------------
sudo -u ec2-user git clone "$REPO_CASO" "$HOME_DIR/ADY1103-Activities"
cd "$HOME_DIR/ADY1103-Activities/Casos/AndysMotors/demo"
sudo -u ec2-user cp .env.example .env
# Clave de la BD propia y token del panel de fallas (el mismo que usa el script del EFT)
sed -i "s/^DB_PASSWORD=.*/DB_PASSWORD=Andys.$(openssl rand -hex 6)/" .env
sed -i 's/^ANDYS_ADMIN_TOKEN=.*/ANDYS_ADMIN_TOKEN=andys-lab/' .env
mkdir -p /var/log/andysmotors
docker build -t andys-motors:local ./app
docker compose --profile todo up -d

# --- 3. Stack de monitoreo de este repositorio --------------------------------
# La instancia descarga el kit con su propio rol (LabInstanceProfile), sin llaves.
mkdir -p "$HOME_DIR/andysmotors-observabilidad-eft"
aws s3 cp "s3://$BUCKET/kit/andysmotors-observabilidad-eft.tar.gz" /tmp/kit.tar.gz
tar xzf /tmp/kit.tar.gz -C "$HOME_DIR/andysmotors-observabilidad-eft"
chown -R ec2-user: "$HOME_DIR/andysmotors-observabilidad-eft"
cd "$HOME_DIR/andysmotors-observabilidad-eft/infraestructura"
GRAFANA_PASS="Andys-$(openssl rand -hex 8)"
echo "$GRAFANA_PASS" > "$HOME_DIR/grafana_admin.txt"
chmod 600 "$HOME_DIR/grafana_admin.txt"; chown ec2-user: "$HOME_DIR/grafana_admin.txt"
echo "GRAFANA_ADMIN_PASSWORD=$GRAFANA_PASS" > .env
chmod 600 .env
docker compose up -d

# --- 4. CloudWatch Agent ------------------------------------------------------
# Usa el rol de la instancia (LabInstanceProfile): no hay llaves en ningun archivo.
/opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl -a fetch-config -m ec2 -s \
  -c "file:$HOME_DIR/andysmotors-observabilidad-eft/cloudwatch/amazon-cloudwatch-agent.json"

# --- 5. Puente Prometheus -> CloudWatch (systemd) -----------------------------
cat > /etc/systemd/system/andys-puente-cloudwatch.service <<UNIT
[Unit]
Description=Andys Motors - puente de metricas de negocio Prometheus -> CloudWatch
After=docker.service network-online.target
Wants=network-online.target

[Service]
ExecStart=/usr/bin/python3 $HOME_DIR/andysmotors-observabilidad-eft/instrumentacion/puente_prometheus_cloudwatch.py
Restart=always
RestartSec=10
User=ec2-user

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable --now andys-puente-cloudwatch.service

echo "=== Bootstrap terminado: $(date -Is) ==="
touch /var/log/andysmotors-eft-bootstrap.ok
