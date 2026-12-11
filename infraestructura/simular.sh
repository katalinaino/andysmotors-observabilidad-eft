#!/bin/bash
# =============================================================================
# simular.sh - lanza y sigue la simulacion del INC-2026-1114 en la instancia,
# desde CloudShell, con AWS Systems Manager (sin abrir SSH).
#
#   bash infraestructura/simular.sh verificar      # bootstrap terminado y targets UP
#   bash infraestructura/simular.sh iniciar [6]    # velocidad 6 = ~62 min (12 = ~31 min)
#   bash infraestructura/simular.sh estado         # ultimas lineas de la simulacion
#   bash infraestructura/simular.sh bitacora       # imprime la bitacora CSV
#
# Si SSM no estuviera disponible, lo mismo se hace por EC2 Instance Connect:
#   cd ~/ADY1103-Activities/Casos/AndysMotors/eft
#   ANDYS_ADMIN_TOKEN=andys-lab nohup python3 scripts/simular_incidente.py \
#     --salida ~/evidencias > ~/evidencias/simulacion.log 2>&1 &
# =============================================================================
set -euo pipefail
export AWS_DEFAULT_REGION=us-east-1
ACCION="${1:-estado}"
VELOCIDAD="${2:-6}"
INSTANCIA=$(aws ec2 describe-instances --filters Name=tag:Name,Values=andysmotors-eft Name=instance-state-name,Values=running \
  --query "Reservations[0].Instances[0].InstanceId" --output text)

remoto() {   # ejecuta un comando en la instancia y muestra su salida
  local id
  # executionTimeout=7200: el limite por defecto de SSM es 3600 s. En mi corrida
  # la simulacion se detuvo a los 3.600 s exactos (despues de apagar la ultima
  # falla y antes del hito de cierre 15:10), coincidiendo con ese limite.
  id=$(aws ssm send-command --instance-ids "$INSTANCIA" --document-name AWS-RunShellScript \
       --parameters "commands=[\"$1\"],executionTimeout=[\"7200\"]" --query Command.CommandId --output text)
  aws ssm wait command-executed --command-id "$id" --instance-id "$INSTANCIA" 2>/dev/null || true
  aws ssm get-command-invocation --command-id "$id" --instance-id "$INSTANCIA" \
    --query StandardOutputContent --output text
}

case "$ACCION" in
  verificar)
    remoto "ls /var/log/andysmotors-eft-bootstrap.ok && tail -n 3 /var/log/andysmotors-eft-bootstrap.log; curl -s localhost:9090/api/v1/targets | python3 -c 'import json,sys; t=json.load(sys.stdin)[\\\"data\\\"][\\\"activeTargets\\\"]; print(sum(x[\\\"health\\\"]==\\\"up\\\" for x in t), \\\"de\\\", len(t), \\\"targets UP\\\")'" ;;
  iniciar)
    remoto "sudo -u ec2-user bash -lc 'mkdir -p ~/evidencias && cd ~/ADY1103-Activities/Casos/AndysMotors/eft && ANDYS_ADMIN_TOKEN=andys-lab nohup python3 scripts/simular_incidente.py --velocidad $VELOCIDAD --salida ~/evidencias > ~/evidencias/simulacion.log 2>&1 < /dev/null & sleep 15; tail -n 12 ~/evidencias/simulacion.log'" ;;
  estado)
    remoto "tail -n 25 /home/ec2-user/evidencias/simulacion.log" ;;
  bitacora)
    remoto "cat /home/ec2-user/evidencias/bitacora_incidente_*.csv" ;;
  *) echo "Accion desconocida: $ACCION"; exit 1 ;;
esac
