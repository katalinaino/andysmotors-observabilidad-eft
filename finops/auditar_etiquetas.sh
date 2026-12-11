#!/bin/bash
# =============================================================================
# auditar_etiquetas.sh - verifica que TODOS los recursos de la solucion tengan
# las 5 claves de la taxonomia (Entorno, Responsable, CentroDeCostos, Proyecto,
# Plataforma). Cruza el inventario real de cada servicio con sus etiquetas, asi
# un recurso que nunca fue etiquetado aparece como NO CUMPLE (la Tagging API
# por si sola no lo mostraria).
#   bash finops/auditar_etiquetas.sh
# =============================================================================
export AWS_DEFAULT_REGION=us-east-1 AWS_PAGER=""
CLAVES="Entorno Responsable CentroDeCostos Proyecto Plataforma"
CUENTA=$(aws sts get-caller-identity --query Account --output text)
total=0; ok=0
revisar() {  # $1 = tipo, $2 = nombre, $3 = etiquetas en formato "k=v k=v"
  local faltan=""
  for c in $CLAVES; do [[ " $3 " == *" $c="* ]] || faltan="$faltan $c"; done
  total=$((total+1))
  local plat; plat=$(tr ' ' '\n' <<< "$3" | grep '^Plataforma=' | cut -d= -f2)
  if [[ -z "$faltan" ]]; then ok=$((ok+1)); printf "  CUMPLE     %-16s %-46s Plataforma=%s\n" "$1" "$2" "$plat"
  else printf "  NO CUMPLE  %-16s %-46s falta:%s\n" "$1" "$2" "$faltan"; fi
}
echo "Auditoria de etiquetas FinOps - cuenta $CUENTA - $(date '+%F %T %Z')"
for id in $(aws ec2 describe-instances --filters Name=tag:Name,Values=andysmotors-eft Name=instance-state-name,Values=running --query "Reservations[].Instances[].InstanceId" --output text); do
  revisar "ec2-instancia" "$id (andysmotors-eft)" "$(aws ec2 describe-tags --filters Name=resource-id,Values=$id --query 'Tags[].[Key,Value]' --output text | awk '{printf "%s=%s ",$1,$2}')"
  for v in $(aws ec2 describe-volumes --filters Name=attachment.instance-id,Values=$id --query "Volumes[].VolumeId" --output text); do
    revisar "ebs-volumen" "$v" "$(aws ec2 describe-tags --filters Name=resource-id,Values=$v --query 'Tags[].[Key,Value]' --output text | awk '{printf "%s=%s ",$1,$2}')"; done
done
sg=$(aws ec2 describe-security-groups --filters Name=group-name,Values=andysmotors-eft-sg --query "SecurityGroups[0].GroupId" --output text)
revisar "security-group" "$sg (andysmotors-eft-sg)" "$(aws ec2 describe-tags --filters Name=resource-id,Values=$sg --query 'Tags[].[Key,Value]' --output text | awk '{printf "%s=%s ",$1,$2}')"
for lg in /andysmotors/plataformas /andysmotors/pagos; do
  revisar "log-group" "$lg" "$(aws logs list-tags-for-resource --resource-arn arn:aws:logs:us-east-1:$CUENTA:log-group:$lg --query 'tags' --output json | python3 -c 'import json,sys;print(" ".join(f"{k}={v}" for k,v in json.load(sys.stdin).items()))')"
done
t=arn:aws:sns:us-east-1:$CUENTA:andysmotors-alertas
revisar "sns-topico" "andysmotors-alertas" "$(aws sns list-tags-for-resource --resource-arn $t --query 'Tags[].[Key,Value]' --output text | awk '{printf "%s=%s ",$1,$2}')"
for a in $(aws cloudwatch describe-alarms --alarm-name-prefix AndysMotors- --query "MetricAlarms[].AlarmArn" --output text); do
  revisar "alarma" "${a##*:}" "$(aws cloudwatch list-tags-for-resource --resource-arn $a --query 'Tags[].[Key,Value]' --output text | awk '{printf "%s=%s ",$1,$2}')"; done
d=arn:aws:cloudwatch::$CUENTA:dashboard/AndysMotors-INC-2026-1114-Unificado
revisar "dashboard-cw" "AndysMotors-INC-2026-1114-Unificado" "$(aws cloudwatch list-tags-for-resource --resource-arn $d --query 'Tags[].[Key,Value]' --output text | awk '{printf "%s=%s ",$1,$2}')"
b=andysmotors-eft-kit-$CUENTA
revisar "s3-bucket" "$b" "$(aws s3api get-bucket-tagging --bucket $b --query 'TagSet[].[Key,Value]' --output text | awk '{printf "%s=%s ",$1,$2}')"
echo "Resultado: $ok de $total recursos cumplen la taxonomia completa ($((100*ok/total)) %)"
