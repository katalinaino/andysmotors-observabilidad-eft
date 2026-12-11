#!/bin/bash
# =============================================================================
# actualizar.sh - publica en la instancia los cambios de configuracion del repo
# (dashboards, reglas, prometheus.yml) sin recrear nada. Desde CloudShell:
#   bash infraestructura/actualizar.sh
# Sube el kit a S3 y, por SSM, la instancia lo descarga y recrea el contenedor
# de Prometheus (un archivo montado con bind mount no ve el archivo nuevo con un
# simple /-/reload si tar lo reemplazo). Grafana relee los dashboards solo (30 s).
# =============================================================================
set -euo pipefail
export AWS_DEFAULT_REGION=us-east-1 AWS_PAGER=""
RAIZ="$(cd "$(dirname "$0")/.." && pwd)"
CUENTA=$(aws sts get-caller-identity --query Account --output text)
BUCKET="andysmotors-eft-kit-$CUENTA"
tar czf /tmp/kit.tar.gz -C "$RAIZ" --exclude=.git --exclude=evidencias --exclude=presentacion .
aws s3 cp /tmp/kit.tar.gz "s3://$BUCKET/kit/andysmotors-observabilidad-eft.tar.gz" >/dev/null
INSTANCIA=$(aws ec2 describe-instances --filters Name=tag:Name,Values=andysmotors-eft Name=instance-state-name,Values=running \
  --query "Reservations[0].Instances[0].InstanceId" --output text)
ID=$(aws ssm send-command --instance-ids "$INSTANCIA" --document-name AWS-RunShellScript --parameters \
  'commands=["cd /home/ec2-user/andysmotors-observabilidad-eft && aws s3 cp s3://'"$BUCKET"'/kit/andysmotors-observabilidad-eft.tar.gz /tmp/kit.tar.gz && tar xzf /tmp/kit.tar.gz && chown -R ec2-user: . && cd infraestructura && docker compose up -d --force-recreate prometheus && echo actualizado"]' \
  --query Command.CommandId --output text)
aws ssm wait command-executed --command-id "$ID" --instance-id "$INSTANCIA" || true
aws ssm get-command-invocation --command-id "$ID" --instance-id "$INSTANCIA" --query StandardOutputContent --output text
