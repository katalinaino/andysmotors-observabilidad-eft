#!/usr/bin/env python3
"""
puente_prometheus_cloudwatch.py - inyecta en CloudWatch las métricas de negocio
calculadas en Prometheus (camino 2 de la sección 4.4 de la guía del docente).

Por qué existe
--------------
Los filtros métricos de CloudWatch Logs cuentan EVENTOS de log (un agendamiento
descartado, un pago fallido). Pero hay indicadores que no están en ningún log y
que Prometheus ya calcula con sus reglas de registro: la tasa de éxito de cada
plataforma de negocio y la pérdida estimada en pesos por minuto. Este puente los
lee de Prometheus cada 60 s y los publica en el namespace AndysMotors/Negocio,
para que el dashboard unificado de CloudWatch muestre, en un solo lugar, los
logs del incidente y su traducción a negocio y dinero.

Decisiones FinOps (coherentes con el Escenario B de mi EP4)
-----------------------------------------------------------
- Dimensión "Plataforma" y NO "InstanceId": el SLO se compromete por plataforma;
  si la plataforma escala a 6 instancias, la cantidad de series no se multiplica.
- 2 métricas x 3 plataformas = 6 series personalizadas (USD 1,80/mes).
- UNA llamada PutMetricData por minuto con todas las series (batch): 43.800
  llamadas al mes, en vez de una llamada por métrica cada 10 s.
- Resolución estándar (60 s): la alarma de negocio evalúa por minuto.

Seguridad
---------
No hay credenciales en el código: boto3 usa el rol de la instancia
(LabInstanceProfile / LabRole) que entrega el servicio de metadatos de EC2.

Uso
---
    python3 puente_prometheus_cloudwatch.py               # publica cada 60 s
    python3 puente_prometheus_cloudwatch.py --simulacro   # solo imprime, no publica
"""
import argparse
import json
import logging
import math
import time
import urllib.parse
import urllib.request

NAMESPACE = "AndysMotors/Negocio"
REGION = "us-east-1"

# Plataforma -> (regla de Prometheus con la tasa de éxito, regla con la pérdida CLP/min)
# Las reglas están definidas en prometheus/reglas_andysmotors.yml.
INDICADORES = {
    "agenda": ("andys:agenda_exito:ratio2m", "andys:perdida_agenda_clp:por_minuto"),
    "crm": ("andys:crm_vinculacion:ratio2m", "andys:perdida_crm_clp:por_minuto"),
    "pagos": ("andys:pagos_exito:ratio2m", "andys:perdida_pagos_clp:por_minuto"),
}

logging.basicConfig(level=logging.INFO, format="%(asctime)s [%(levelname)s] %(message)s")
log = logging.getLogger("puente")


def consultar(prometheus: str, expr: str):
    """Valor instantáneo de una expresión PromQL, o None si no hay dato."""
    url = f"{prometheus}/api/v1/query?" + urllib.parse.urlencode({"query": expr})
    with urllib.request.urlopen(url, timeout=5) as resp:
        datos = json.load(resp)
    resultado = datos.get("data", {}).get("result", [])
    if not resultado:
        return None
    valor = float(resultado[0]["value"][1])
    # Sin tráfico la división de la tasa de éxito da NaN: no se publica.
    return None if math.isnan(valor) or math.isinf(valor) else valor


def armar_lote(prometheus: str):
    lote = []
    for plataforma, (regla_exito, regla_perdida) in INDICADORES.items():
        dim = [{"Name": "Plataforma", "Value": plataforma}]
        exito = consultar(prometheus, regla_exito)
        perdida = consultar(prometheus, regla_perdida)
        if exito is not None:
            lote.append({"MetricName": "TasaExitoNegocio", "Dimensions": dim,
                         "Value": round(100 * exito, 2), "Unit": "Percent"})
        if perdida is not None:
            lote.append({"MetricName": "PerdidaEstimadaCLPporMinuto", "Dimensions": dim,
                         "Value": round(perdida, 0), "Unit": "None"})
    return lote


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[1])
    parser.add_argument("--prometheus", default="http://localhost:9090")
    parser.add_argument("--intervalo", type=int, default=60, help="segundos entre publicaciones")
    parser.add_argument("--simulacro", action="store_true", help="no publica, solo muestra el lote")
    args = parser.parse_args()

    cliente = None
    if not args.simulacro:
        import boto3  # solo se necesita para publicar
        cliente = boto3.client("cloudwatch", region_name=REGION)

    log.info("Puente iniciado: %s -> %s cada %d s", args.prometheus, NAMESPACE, args.intervalo)
    while True:
        inicio = time.monotonic()
        try:
            lote = armar_lote(args.prometheus)
            if not lote:
                log.info("Sin datos todavía (no hay tráfico de negocio)")
            elif args.simulacro:
                log.info("Simulacro: %s", json.dumps(lote, ensure_ascii=False))
            else:
                # 6 datos como máximo: cabe de sobra en una sola llamada (límite 1.000).
                cliente.put_metric_data(Namespace=NAMESPACE, MetricData=lote)
                log.info("Publicadas %d series en %s", len(lote), NAMESPACE)
        except Exception as exc:  # un fallo puntual no debe botar el servicio
            log.warning("No se pudo publicar este ciclo: %s", exc)
        time.sleep(max(1, args.intervalo - (time.monotonic() - inicio)))


if __name__ == "__main__":
    main()
