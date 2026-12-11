#!/bin/bash
# =============================================================================
# desplegar.sh - crea toda la solucion de observabilidad en AWS (Learner Lab)
# -----------------------------------------------------------------------------
# Se ejecuta desde AWS CloudShell (us-east-1), que ya trae AWS CLI y las
# credenciales temporales del laboratorio. Es idempotente: si se vuelve a
# correr, actualiza lo que existe en vez de duplicarlo.
#
#   git clone https://github.com/katalinaino/andysmotors-observabilidad-eft.git
#   cd andysmotors-observabilidad-eft
#   bash infraestructura/desplegar.sh <correo-soporte> <ip-publica-del-equipo>
#
# Crea, en este orden (el monitoreo y la alarma quedan listos ANTES de simular):
#   1. Log groups con retencion (30 / 90 dias)         -> AC-4, hallazgo EP4
#   2. Filtros metricos -> namespace AndysMotors       -> AC-5
#   3. Topico SNS + suscripcion por correo             -> AC-5
#   4. Alarmas de negocio ligadas a los filtros        -> AC-5
#   5. Bucket S3 con el kit + Security Group + EC2   -> AC-1, AC-2, AC-3
#   6. Dashboard unificado de CloudWatch               -> AC-4
#   7. Etiquetas FinOps en todos los recursos          -> AC-6
#   8. Presupuesto mensual de AWS Budgets con avisos   -> AC-7 (IL 4.3)
# =============================================================================
set -euo pipefail

CORREO="${1:?Uso: bash infraestructura/desplegar.sh <correo-soporte> <ip-publica/32>}"
IP_EQUIPO="${2:?Falta la IP publica del equipo de soporte, por ejemplo 200.1.2.3/32}"
[[ "$IP_EQUIPO" == */* ]] || IP_EQUIPO="$IP_EQUIPO/32"

export AWS_DEFAULT_REGION=us-east-1
RAIZ="$(cd "$(dirname "$0")/.." && pwd)"
CUENTA=$(aws sts get-caller-identity --query Account --output text)
NOMBRE=andysmotors-eft
TOPICO=andysmotors-alertas

# --- Taxonomia de etiquetas (la misma de mi EP4) -------------------------------
# Entorno · Responsable · CentroDeCostos · Proyecto · Plataforma
ETQ_BASE="Entorno=laboratorio,Responsable=sre@andysmotors.cl,CentroDeCostos=cc-300-ti-plataforma,Proyecto=andysmotors-observabilidad"
etq_lista() {  # formato Key=..,Value=.. para EC2 / SNS / CloudWatch
  local plat="$1"
  echo "Key=Entorno,Value=laboratorio Key=Responsable,Value=sre@andysmotors.cl Key=CentroDeCostos,Value=cc-300-ti-plataforma Key=Proyecto,Value=andysmotors-observabilidad Key=Plataforma,Value=$plat"
}
etq_mapa() {   # formato k=v,k=v para CloudWatch Logs
  echo "$ETQ_BASE,Plataforma=$1"
}

echo "== Cuenta $CUENTA, region $AWS_DEFAULT_REGION"

# --- 1. Log groups con retencion ---------------------------------------------
for par in "/andysmotors/plataformas:30:compartida" "/andysmotors/pagos:90:pagos"; do
  IFS=: read -r lg dias plat <<< "$par"
  aws logs create-log-group --log-group-name "$lg" 2>/dev/null || echo "   $lg ya existia: se reutiliza"
  aws logs put-retention-policy --log-group-name "$lg" --retention-in-days "$dias"
  aws logs tag-log-group --log-group-name "$lg" --tags "$(etq_mapa "$plat")"
  echo "   log group $lg -> retencion $dias dias"
done

# --- 2. Filtros metricos -------------------------------------------------------
python3 - "$RAIZ/cloudwatch/filtros_metricos.json" <<'PY' > /tmp/filtros.sh
import json, shlex, sys
for f in json.load(open(sys.argv[1])):
    tr = [{"metricName": f["metrica"], "metricNamespace": "AndysMotors", "metricValue": f["valor"]}]
    if f["valor"] == "1":
        tr[0]["defaultValue"] = 0   # 0 cuando llegan logs que no calzan: la razon de la alarma no queda vacia
    print("aws logs put-metric-filter --log-group-name {} --filter-name {} --filter-pattern {} --metric-transformations {}".format(
        shlex.quote(f["logGroup"]), shlex.quote(f["nombre"]), shlex.quote(f["patron"]), shlex.quote(json.dumps(tr))))
    print("echo '   filtro {} -> AndysMotors/{}'".format(f["nombre"], f["metrica"]))
PY
bash /tmp/filtros.sh

# --- 3. SNS ------------------------------------------------------------------------
TOPIC_ARN=$(aws sns create-topic --name "$TOPICO" --query TopicArn --output text)
aws sns tag-resource --resource-arn "$TOPIC_ARN" --tags $(etq_lista compartida)
YA_SUSCRITO=$(aws sns list-subscriptions-by-topic --topic-arn "$TOPIC_ARN" \
  --query "Subscriptions[?Endpoint=='$CORREO'].SubscriptionArn" --output text)
if [[ -z "$YA_SUSCRITO" ]]; then
  aws sns subscribe --topic-arn "$TOPIC_ARN" --protocol email --notification-endpoint "$CORREO" >/dev/null
  echo "   suscripcion creada: CONFIRMA el correo de AWS en $CORREO antes de simular"
else
  echo "   suscripcion existente: $YA_SUSCRITO"
fi

# --- 4. Alarmas ----------------------------------------------------------------------
for f in "$RAIZ"/cloudwatch/alarmas/*.json; do
  sed "s|__SNS_TOPIC_ARN__|$TOPIC_ARN|g" "$f" > /tmp/alarma.json
  aws cloudwatch put-metric-alarm --cli-input-json file:///tmp/alarma.json
  echo "   alarma $(python3 -c "import json;print(json.load(open('/tmp/alarma.json'))['AlarmName'])")"
done

# --- 5. Kit en S3, red e instancia ---------------------------------------------------
# El repositorio se empaqueta y se sube a un bucket privado: la instancia lo
# descarga con su rol al arrancar. Asi se despliega exactamente esta version.
BUCKET="andysmotors-eft-kit-$CUENTA"
aws s3api head-bucket --bucket "$BUCKET" 2>/dev/null || aws s3api create-bucket --bucket "$BUCKET" >/dev/null
aws s3api put-public-access-block --bucket "$BUCKET" --public-access-block-configuration \
  BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
aws s3api put-bucket-tagging --bucket "$BUCKET" --tagging \
  "TagSet=[{Key=Entorno,Value=laboratorio},{Key=Responsable,Value=sre@andysmotors.cl},{Key=CentroDeCostos,Value=cc-300-ti-plataforma},{Key=Proyecto,Value=andysmotors-observabilidad},{Key=Plataforma,Value=compartida}]"
tar czf /tmp/kit.tar.gz -C "$RAIZ" --exclude=.git --exclude=evidencias --exclude=presentacion .
aws s3 cp /tmp/kit.tar.gz "s3://$BUCKET/kit/andysmotors-observabilidad-eft.tar.gz" >/dev/null
sed "s/__BUCKET__/$BUCKET/" "$RAIZ/infraestructura/user_data.sh" > /tmp/user_data.sh
echo "   kit subido a s3://$BUCKET/kit/"

VPC=$(aws ec2 describe-vpcs --filters Name=is-default,Values=true --query "Vpcs[0].VpcId" --output text)
# us-east-1e no ofrece t3: se elige la subred por defecto de us-east-1a
SUBNET=$(aws ec2 describe-subnets --filters Name=vpc-id,Values="$VPC" Name=availability-zone,Values=us-east-1a \
  --query "Subnets[0].SubnetId" --output text)
SG=$(aws ec2 describe-security-groups --filters Name=group-name,Values="$NOMBRE-sg" Name=vpc-id,Values="$VPC" \
  --query "SecurityGroups[0].GroupId" --output text)
if [[ "$SG" == "None" ]]; then
  SG=$(aws ec2 create-security-group --group-name "$NOMBRE-sg" --vpc-id "$VPC" \
    --description "Andys Motors EFT: sitio publico, SSH y monitoreo solo desde la IP de soporte" --query GroupId --output text)
  # 22 abierto: EC2 Instance Connect de la consola entra desde rangos de AWS
  aws ec2 authorize-security-group-ingress --group-id "$SG" --ip-permissions \
    "IpProtocol=tcp,FromPort=22,ToPort=22,IpRanges=[{CidrIp=0.0.0.0/0,Description=SSH-InstanceConnect}]" \
    "IpProtocol=tcp,FromPort=80,ToPort=80,IpRanges=[{CidrIp=0.0.0.0/0,Description=Sitio-publico-HAProxy}]" \
    "IpProtocol=tcp,FromPort=3000,ToPort=3000,IpRanges=[{CidrIp=$IP_EQUIPO,Description=Grafana-solo-soporte}]" \
    "IpProtocol=tcp,FromPort=9090,ToPort=9090,IpRanges=[{CidrIp=$IP_EQUIPO,Description=Prometheus-solo-soporte}]" \
    "IpProtocol=tcp,FromPort=8404,ToPort=8404,IpRanges=[{CidrIp=$IP_EQUIPO,Description=HAProxy-stats-solo-soporte}]" >/dev/null
fi
aws ec2 create-tags --resources "$SG" --tags $(etq_lista compartida) "Key=Name,Value=$NOMBRE-sg"

INSTANCIA=$(aws ec2 describe-instances --filters Name=tag:Name,Values="$NOMBRE" \
  Name=instance-state-name,Values=pending,running,stopped --query "Reservations[0].Instances[0].InstanceId" --output text)
if [[ "$INSTANCIA" == "None" ]]; then
  AMI=$(aws ssm get-parameter --name /aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64 \
    --query Parameter.Value --output text)
  ETQ_EC2="{Key=Name,Value=$NOMBRE},{Key=Entorno,Value=laboratorio},{Key=Responsable,Value=sre@andysmotors.cl},{Key=CentroDeCostos,Value=cc-300-ti-plataforma},{Key=Proyecto,Value=andysmotors-observabilidad},{Key=Plataforma,Value=compartida}"
  INSTANCIA=$(aws ec2 run-instances --image-id "$AMI" --instance-type t3.medium --key-name vockey \
    --subnet-id "$SUBNET" --security-group-ids "$SG" --associate-public-ip-address \
    --iam-instance-profile Name=LabInstanceProfile \
    --block-device-mappings "DeviceName=/dev/xvda,Ebs={VolumeSize=30,VolumeType=gp3,DeleteOnTermination=true}" \
    --metadata-options "HttpTokens=required,HttpPutResponseHopLimit=2" \
    --user-data file:///tmp/user_data.sh \
    --tag-specifications "ResourceType=instance,Tags=[$ETQ_EC2]" "ResourceType=volume,Tags=[$ETQ_EC2]" \
      "ResourceType=network-interface,Tags=[$ETQ_EC2]" \
    --query "Instances[0].InstanceId" --output text)
  echo "   instancia $INSTANCIA creada (t3.medium, LabInstanceProfile)"
  aws ec2 wait instance-running --instance-ids "$INSTANCIA"
else
  echo "   instancia $INSTANCIA ya existia: se reutiliza"
fi
IP=$(aws ec2 describe-instances --instance-ids "$INSTANCIA" --query "Reservations[0].Instances[0].PublicIpAddress" --output text)

# --- 6. Dashboard unificado de CloudWatch ------------------------------------------
sed -e "s/__ACCOUNT__/$CUENTA/g" -e "s/__INSTANCE__/$INSTANCIA/g" "$RAIZ/cloudwatch/dashboard_unificado.json" > /tmp/dash.json
aws cloudwatch put-dashboard --dashboard-name AndysMotors-INC-2026-1114-Unificado --dashboard-body file:///tmp/dash.json >/dev/null
echo "   dashboard AndysMotors-INC-2026-1114-Unificado"

# --- 7. Etiquetas en alarmas y dashboard (put-metric-alarm ya las trae; se reafirman) -
aws cloudwatch tag-resource --resource-arn "arn:aws:cloudwatch::$CUENTA:dashboard/AndysMotors-INC-2026-1114-Unificado" \
  --tags $(etq_lista compartida)

# --- 8. Presupuesto de costos (AWS Budgets) -------------------------------------------
# Limite = costo mensual proyectado de la observabilidad (USD 331,32, ver
# finops/proyeccion_costos.md). Avisa por correo al superar el 80 % del gasto real
# y cuando el pronostico del mes supera el 100 %. Filtra por la etiqueta Proyecto,
# asi solo cuenta lo que pertenece a la observabilidad y no el resto de la cuenta.
# (En produccion la etiqueta debe estar activada como "cost allocation tag" en la
# cuenta de pagos; en Learner Lab esa activacion esta bloqueada para la cuenta.)
PRESUPUESTO=AndysMotors-Observabilidad-Mensual
aws budgets describe-budget --account-id "$CUENTA" --budget-name "$PRESUPUESTO" >/dev/null 2>&1 || \
aws budgets create-budget --account-id "$CUENTA" \
  --budget '{"BudgetName":"'"$PRESUPUESTO"'","BudgetLimit":{"Amount":"331.32","Unit":"USD"},"TimeUnit":"MONTHLY","BudgetType":"COST","CostFilters":{"TagKeyValue":["user:Proyecto$andysmotors-observabilidad"]}}' \
  --notifications-with-subscribers '[
    {"Notification":{"NotificationType":"ACTUAL","ComparisonOperator":"GREATER_THAN","Threshold":80,"ThresholdType":"PERCENTAGE"},
     "Subscribers":[{"SubscriptionType":"EMAIL","Address":"'"$CORREO"'"}]},
    {"Notification":{"NotificationType":"FORECASTED","ComparisonOperator":"GREATER_THAN","Threshold":100,"ThresholdType":"PERCENTAGE"},
     "Subscribers":[{"SubscriptionType":"EMAIL","Address":"'"$CORREO"'"}]}]'
aws budgets tag-resource --resource-arn "arn:aws:budgets::$CUENTA:budget/$PRESUPUESTO" --resource-tags $(etq_lista compartida)
echo "   presupuesto $PRESUPUESTO (USD 331,32/mes, avisos 80 % real y 100 % pronosticado)"

cat <<FIN

================================================================================
 Listo. La instancia tarda ~6 minutos en terminar el arranque (user_data).
   Sitio Andys Motors : http://$IP
   Grafana            : http://$IP:3000   (solo desde $IP_EQUIPO)
   Prometheus         : http://$IP:9090/targets
   Dashboard CW       : https://us-east-1.console.aws.amazon.com/cloudwatch/home?region=us-east-1#dashboards/dashboard/AndysMotors-INC-2026-1114-Unificado
 Siguiente paso: confirmar la suscripcion SNS y luego
   bash infraestructura/simular.sh
================================================================================
FIN
