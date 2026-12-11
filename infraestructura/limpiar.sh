#!/bin/bash
# =============================================================================
# limpiar.sh - elimina lo creado por desplegar.sh (correr DESPUES de guardar
# todas las evidencias). El Learner Lab cuenta tambien las instancias detenidas
# dentro de su tope, por eso la instancia se TERMINA, no se detiene.
# =============================================================================
set -uo pipefail
export AWS_DEFAULT_REGION=us-east-1
INSTANCIA=$(aws ec2 describe-instances --filters Name=tag:Name,Values=andysmotors-eft \
  Name=instance-state-name,Values=pending,running,stopped --query "Reservations[].Instances[].InstanceId" --output text)
[[ -n "$INSTANCIA" ]] && aws ec2 terminate-instances --instance-ids $INSTANCIA >/dev/null && \
  aws ec2 wait instance-terminated --instance-ids $INSTANCIA && echo "instancia(s) $INSTANCIA terminada(s)"
SG=$(aws ec2 describe-security-groups --filters Name=group-name,Values=andysmotors-eft-sg --query "SecurityGroups[0].GroupId" --output text)
[[ "$SG" != "None" ]] && aws ec2 delete-security-group --group-id "$SG" && echo "security group $SG eliminado"
aws cloudwatch delete-alarms --alarm-names AndysMotors-Agenda-NoPersiste AndysMotors-CRM-OportunidadesHuerfanas \
  AndysMotors-Pagos-ExitoBajoSLO AndysMotors-Pagos-Lentos && echo "alarmas eliminadas"
aws cloudwatch delete-dashboards --dashboard-names AndysMotors-INC-2026-1114-Unificado && echo "dashboard eliminado"
for f in agenda-solicitados agenda-descartados crm-oportunidades-creadas crm-oportunidades-huerfanas errores-aplicacion; do
  aws logs delete-metric-filter --log-group-name /andysmotors/plataformas --filter-name "$f"; done
for f in pagos-procesados pagos-fallidos pagos-duracion; do
  aws logs delete-metric-filter --log-group-name /andysmotors/pagos --filter-name "$f"; done
echo "filtros metricos eliminados"
CUENTA=$(aws sts get-caller-identity --query Account --output text)
aws s3 rm "s3://andysmotors-eft-kit-$CUENTA" --recursive >/dev/null && aws s3api delete-bucket --bucket "andysmotors-eft-kit-$CUENTA" && echo "bucket del kit eliminado"
aws budgets delete-budget --account-id "$CUENTA" --budget-name AndysMotors-Observabilidad-Mensual 2>/dev/null && echo "presupuesto eliminado"
# Los log groups NO se borran: tienen retencion (30/90 dias) y expiran solos.
# Para borrarlos de inmediato:
#   aws logs delete-log-group --log-group-name /andysmotors/plataformas
#   aws logs delete-log-group --log-group-name /andysmotors/pagos
# El topico SNS se conserva para futuras alarmas; para borrarlo:
#   aws sns delete-topic --topic-arn arn:aws:sns:us-east-1:<cuenta>:andysmotors-alertas
