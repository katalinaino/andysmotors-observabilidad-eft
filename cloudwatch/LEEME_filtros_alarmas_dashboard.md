# Explicación de los JSON de CloudWatch

El formato JSON no admite comentarios. Por eso cada objeto lleva un campo propio que lo explica (`para_que` en los filtros, `AlarmDescription` en las alarmas, `title` en cada widget), y aquí se explica cada archivo campo por campo.

## `filtros_metricos.json`: de línea de log a métrica

`desplegar.sh` lee cada objeto y ejecuta `aws logs put-metric-filter`. Cada vez que una línea de log cumple el `patron`, CloudWatch suma `valor` a la métrica `metrica` del namespace `AndysMotors`.

| Campo | Qué hace |
|---|---|
| `logGroup` | Log group donde se busca: `/andysmotors/plataformas` (30 días de retención) o `/andysmotors/pagos` (90 días). |
| `nombre` | Nombre del filtro en la consola. |
| `metrica` | Métrica personalizada que se crea en el namespace `AndysMotors`. |
| `valor` | `1` cuenta eventos. `$.duracion_ms` toma el valor del campo JSON, y así se obtiene la duración del pago. |
| `patron` | Sintaxis de patrón JSON de CloudWatch: `$.campo` lee un campo de la línea y `&&` exige que se cumplan todas las condiciones. |
| `para_que` | El rol de la métrica en el SLI. |

Los 8 filtros forman 3 pares numerador/denominador y 2 señales de apoyo:

| SLI | Numerador (falla) | Denominador (total) |
|---|---|---|
| Agenda guarda lo pedido (SLO ≥ 99 %) | `AgendamientosDescartados`: línea "agendamiento descartado sin persistir" | `AgendamientosSolicitados`: cada `POST /api/agendamientos` |
| CRM vincula al cliente (SLO ≥ 99 %) | `OportunidadesHuerfanas`: línea "oportunidad creada sin cliente asociado" | `OportunidadesCreadas`: `POST /api/oportunidades` con 201 |
| Pagos aprobados (SLO ≥ 90 %) | `PagosFallidos`: `POST /api/pagos` con status ≥ 400 | `PagosProcesados`: cada `POST /api/pagos` |
| Apoyo | `PagosDuracionMs` (latencia) y `ErroresAplicacion` (todo evento `nivel = error`) | |

El denominador es lo que permite alarmar sobre un **porcentaje** y no sobre un conteo. Así el umbral sigue siendo válido aunque el tráfico crezca.

## `alarmas/*.json`: de métrica a correo

Cada archivo es la entrada de `aws cloudwatch put-metric-alarm --cli-input-json`. `desplegar.sh` reemplaza `__SNS_TOPIC_ARN__` por el ARN real del tópico.

| Campo | Qué hace |
|---|---|
| `AlarmName` / `AlarmDescription` | Nombre y texto que llegan en el correo de SNS: dicen qué SLO se rompió y qué revisar primero. |
| `Metrics[]` con `MetricStat` | Las dos métricas de los filtros (`Sum` por minuto). `ReturnData: false` indica que no se grafican solas. |
| `Metrics[]` con `Expression` | Metric Math: el porcentaje de falla. El `IF(... > 0, ..., 0)` evita dividir por cero cuando no hay tráfico. En pagos se exigen al menos 5 intentos por minuto para que un solo rechazo no dispare la alarma. |
| `Threshold` + `ComparisonOperator` | Umbral = tolerancia del SLO: 1 % (agenda y CRM), 10 % (pagos), 2.000 ms (latencia corporativa). |
| `EvaluationPeriods` / `DatapointsToAlarm` | Ventana de 3 minutos: basta con 2 de 3 minutos sobre el umbral (3 de 3 en pagos, ver README 4.3). Esto evita alertar por un evento aislado. |
| `TreatMissingData: notBreaching` | Si no hay datos (sin tráfico), la alarma no se dispara. La ausencia de métricas la cubre la alerta `PlataformaSinMetricas` de Prometheus. |
| `AlarmActions` / `OKActions` | Publican en el tópico SNS `andysmotors-alertas` al entrar en ALARM y al volver a OK, para que soporte sepa también cuándo se resolvió. |
| `Tags` | Las 5 etiquetas FinOps (Entorno, Responsable, CentroDeCostos, Proyecto, Plataforma). |

`04_pagos_lentos.json` no usa Metric Math. Compara directamente el promedio (`Average`) de `PagosDuracionMs` contra 2.000 ms.

## `dashboard_unificado.json`: el tablero AndysMotors-INC-2026-1114-Unificado

Lo crea `aws cloudwatch put-dashboard`. `desplegar.sh` reemplaza `__ACCOUNT__` e `__INSTANCE__` por los valores reales. Cada elemento de `widgets` tiene `x`, `y`, `width` y `height` (posición en una grilla de 24 columnas), `type` y `properties`.

| Widget (`type`) | Qué muestra | De dónde sale |
|---|---|---|
| `text` | Encabezado con el incidente y los SLO | Texto fijo |
| `alarm` | Estado de las 4 alarmas de negocio | Alarmas de `alarmas/` |
| `metric` (×3) | Pedido contra fallado por minuto en Agenda, CRM y Pagos | Métricas de los filtros |
| `metric` | Duración promedio de pagos con línea de SLO en 2 s (`annotations.horizontal`) | `PagosDuracionMs` |
| `metric` | Errores de aplicación por minuto | `ErroresAplicacion` |
| `metric` | Pérdida estimada en CLP por minuto | Puente Prometheus → CloudWatch (`AndysMotors/Negocio`) |
| `metric` | Tasa de éxito por plataforma con líneas de SLO 99/99/90 | Metric Math sobre los filtros |
| `metric` | CPU (AWS/EC2), memoria y disco (CWAgent) de la instancia | Métricas de AWS y del agente |
| `log` (×4) | Consultas de Logs Insights: errores por plataforma y minuto, descartes por sucursal, latencia p95 y últimos eventos con `request_id` | Log groups `/andysmotors/*` |

Los widgets `log` son la parte "procesada" de los logs: leen las líneas JSON originales y las agregan, sin necesidad de crear más métricas.
