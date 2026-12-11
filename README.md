# Andys Motors · Plan de mejora de observabilidad tras el INC-2026-1114

**Evaluación Final Transversal · ADY1103 Monitoreo y Observabilidad · Duoc UC**<br>
Katalina Inostroza Arancibia · Sección ADY1103_002D · Docente: Andrés Sánchez Ossandón<br>
Rol en el caso: Ingeniera de Observabilidad e Infraestructura

Presentación ejecutiva para la defensa oral (Parte II): [`presentacion/EFT_ADY1103_Presentacion_AndysMotors.pptx`](presentacion/EFT_ADY1103_Presentacion_AndysMotors.pptx)

---

## Declaración de uso de Inteligencia Artificial

Sí utilicé herramientas de IA en esta evaluación.

| Herramienta | Propósito específico |
|---|---|
| Claude (Anthropic), en la app de escritorio con acceso a mi navegador y a mi carpeta del examen | Leer las instrucciones, el post-mortem y el script del docente; redactar y probar los archivos de configuración (Prometheus, reglas PromQL, dashboards de Grafana, CloudWatch Agent, filtros métricos, alarmas, scripts de despliegue); ejecutar el despliegue y la simulación en mi Learner Lab, capturar las evidencias y redactar el borrador de este informe y de la presentación |

**Prompts utilizados** (textuales):

1. "me puedes hacer esta evaluacion porfavor, el profesor tambien dio estas instrucciones, esta abierto el navegador" (adjunté el PDF de instrucciones y pauta de la EFT).
2. Le compartí el anuncio del profesor con el enlace correcto del material: `asanchezo-duoc/ADY1103-Activities/Casos/AndysMotors/eft`.
3. "puedes verificar que no hayan estos errores porfavor" (junto con la lista de errores que el profesor me corrigió en la EP4: SLO propios, coherencia, inventario real, retención y umbral no circular).
4. "lo puedes hacer completo tu porfavor?"
5. "pero no era ese laboratorio, sale el trabajo anterior de veterinaria y sus servicios en la evidencia?" (para cambiar al Learner Lab [183310]).
6. "ya inicie sesion en github" (para que creara y subiera este repositorio).
7. "puedes seguir porfavor?" (para terminar de subir el repositorio y armar la presentación).
8. "puedes revisar que no falte nada en la evaluacion porfavor?" (revisión contra la pauta, que agregó la secuencia de trazabilidad, el presupuesto de AWS Budgets y la explicación de los JSON).

Claude operó mi navegador para el despliegue en AWS (CloudShell), la confirmación de la suscripción SNS, las capturas y la creación de este repositorio. Las imágenes de los dashboards las generó el Grafana Image Renderer en la instancia.

Revisé cada decisión técnica del informe y la puedo defender en la presentación. Los valores de SLO, la taxonomía de etiquetas y el Escenario B de costos son los de mis evaluaciones anteriores (EP2, EP3 y EP4).

---

## Índice

1. [Introducción](#1-introducción)
2. [Planteamiento del problema](#2-planteamiento-del-problema)
3. [Objetivos de la observabilidad](#3-objetivos-de-la-observabilidad)
4. [Desarrollo de la solución](#4-desarrollo-de-la-solución)
5. [Conclusiones](#5-conclusiones)
6. [Estructura del repositorio y cómo reproducirlo](#6-estructura-del-repositorio-y-cómo-reproducirlo)

---

## 1. Introducción

Andys Motors vende vehículos nuevos y usados en cinco sucursales: Santiago Centro, Providencia, Maipú, Concepción y Viña del Mar. La venta no se cierra en la web. El sitio genera **agendamientos de visita** y **solicitudes de contacto**, un ejecutivo convierte esos contactos en oportunidades dentro del **CRM**, y la reserva o el pie se cobra en la plataforma de **Pagos**, que a su vez depende de un **proveedor externo** de autorizaciones. Para el negocio, entonces, una visita agendada que no queda registrada equivale a una venta que probablemente no ocurrirá.

Con los parámetros de la Gerencia Comercial, cada venta deja un margen de CLP 1.332.000, y cada evento perdido tiene un valor esperado distinto según su probabilidad de convertirse en venta:

| Evento perdido | Conversión a venta | Valor esperado |
|---|---|---|
| Agendamiento no guardado | 21 % | CLP 279.720 |
| Oportunidad sin cliente en el CRM | 14 % | CLP 186.480 |
| Reserva que no se pudo pagar | 85 % | CLP 1.132.200 |

Estos tres valores son la base de todo el informe: con ellos se traduce cada falla técnica a pesos.

## 2. Planteamiento del problema

### 2.1 Qué pasó el 14 de noviembre

Durante la Feria de Usados Certificados se encadenaron cuatro fallas entre las 10:12 y las 14:50, y **ninguna alerta se disparó**:

| Hora | Falla (escenario del simulador) | Efecto técnico | Efecto en el negocio |
|---|---|---|---|
| 10:12 | `agenda_silenciosa` | Ninguno: Agenda responde `201` en ~30 ms | 486 visitas confirmadas al cliente que nunca se guardaron |
| 11:05 | `db_lenta` | +300 a 900 ms por consulta en stock, agenda, CRM y pagos | Menos peticiones completadas |
| 11:40 | `gateway_lento` | El proveedor pasa de ~0,25 s a 3-8 s | Pagos lentos |
| 12:10 | `crm_huerfano` | Ninguno | 163 oportunidades sin cliente |
| 12:30 | `gateway_rechazos` | `402` en ~45 % de los pagos (lo normal es 4 %) | 229 de 412 pagos fallidos |

El incidente lo detectó la sucursal Maipú a las 13:20, cuando llegaron clientes con una reserva que no existía. Con eso, el **MTTD fue de 3 h 08 min** y el **MTTR de 4 h 38 min**. El impacto directo fue de **CLP 154.843.440** (≈ USD 163.000).

### 2.2 Por qué no se vio: el comportamiento simulado

Ejecuté el script `simular_incidente.py` del docente sobre el entorno del caso. La bitácora completa está en [`evidencias/bitacora/`](evidencias/bitacora/). El comportamiento observado confirma el diagnóstico del post-mortem:

- Durante `agenda_silenciosa`, **todas** las señales de infraestructura siguen sanas: CPU de la instancia bajo 70 % (y esa carga la ponía el grabador de evidencias, no el incidente; ver 4.5), disponibilidad técnica de Agenda en 100 %, latencia p95 de Agenda en ~4 ms y los cinco *backends* de HAProxy en `UP`. La única señal es que `agendamientos_confirmados_total` se queda plano mientras `agendamientos_solicitados_total` sigue subiendo, junto con las líneas `"agendamiento descartado sin persistir"` en el log.
- `crm_huerfano` tampoco produce errores HTTP. Solo se nota en la diferencia entre `oportunidades_creadas_total` y `oportunidades_vinculadas_total`.
- `gateway_rechazos` produce `402`, que **no es un 5xx**. Por eso la disponibilidad técnica clásica (no-5xx) no lo detecta.
- `db_lenta` y `gateway_lento` sí son visibles en la latencia, pero la única alarma que existía era `CPUUtilization > 80 %`, y la CPU no cambia con ninguna de las cinco fallas.

La causa raíz no es técnica: la observabilidad de Andys Motors se diseñó mirando la infraestructura y no los resultados del negocio. Las métricas y los logs existían, pero nadie los recolectaba, graficaba ni alertaba.

### 2.3 Acuerdos e indicadores de nivel de servicio afectados

Uso mis propios SLO de la EP2 y la EP3 (agenda, CRM, pagos y latencia) y completo con los niveles corporativos del post-mortem donde yo no había definido uno (disponibilidad técnica y SLA):

| SLI | Cómo se mide | SLO | SLA | Observado en el incidente (post-mortem) | Resultado |
|---|---|---|---|---|---|
| Éxito de negocio de Agenda | agendamientos confirmados / solicitados | **≥ 99 %** (mi SLO EP2/EP3) | ≥ 98 % | **0 %** entre 10:12 y 14:50 | Incumplido |
| Vinculación del CRM | oportunidades vinculadas / creadas | **≥ 99 %** (mi SLO EP2/EP3) | — | 163 huérfanas entre 12:10 y 14:35 | Incumplido |
| Éxito de pagos | pagos aprobados / procesados | **≥ 90 %** (mi SLO EP2/EP3) | — | 44,4 % (229 de 412 fallidos) | Incumplido |
| Latencia p95 | p95 por plataforma | **≤ 1 s** (mi objetivo EP2) · ≤ 2 s corporativo | ≤ 3 s | Pagos 7,4 s · Sitio web 1,9 s | Incumplido |
| Disponibilidad técnica | respuestas no-5xx / totales | ≥ 99,5 % corporativo | ≥ 99,0 % | 98,6 % (Pagos 85,9 %) | Incumplido |

El presupuesto de error mensual de todos los SLO se consumió en un solo día. Con un SLO de 99 % sobre una jornada comercial de 10 horas al día y 30 días, Agenda tiene 180 minutos de presupuesto al mes. La falla silenciosa duró 278 minutos.

## 3. Objetivos de la observabilidad

| # | Objetivo | Cómo se mide | Acción del post-mortem |
|---|---|---|---|
| O1 | Detectar cada una de las cinco fallas en **minutos**, no en horas | Tiempo entre la falla (bitácora) y la alerta o alarma | AC-1, AC-2, AC-5 |
| O2 | Ver el negocio, no solo la infraestructura: agendas, oportunidades y pagos | Dashboard de Negocio con semáforo según SLO | AC-2 |
| O3 | Saber **cuánto dinero** se pierde por minuto mientras dura una falla | Dashboard de Costos y Pérdidas en CLP | AC-3 |
| O4 | Centralizar los logs de las seis plataformas y poder seguir una transacción por `request_id` | CloudWatch Logs + dashboard unificado | AC-4 |
| O5 | Avisar a soporte automáticamente, sin depender de un reclamo | Alarma CloudWatch + SNS con correo recibido | AC-5 |
| O6 | Saber quién paga la observabilidad y demostrar que se justifica | Etiquetas en todos los recursos + proyección costo/beneficio | AC-6, AC-7 |

## 4. Desarrollo de la solución

### 4.0 Arquitectura

```
                         EC2 andysmotors-eft (t3.medium · Amazon Linux 2023 · LabInstanceProfile)
                 +--------------------------------------------------------------------------+
 Internet :80 -> | HAProxy :80 :8404 ──> web :8081 ─> stock :8082 / agenda :8083 / crm :8084 |
                 |                  └─> pagos :8085 ─> gateway (proveedor externo) :8086     |
                 |                       postgres :5432                                      |
                 |   /metrics (RED + negocio)            /var/log/andysmotors/*.log (JSON)   |
                 |        │                                         │                        |
                 |        ▼                                         ▼                        |
                 |  Prometheus :9090 <── node_exporter :9100   CloudWatch Agent ─────────────┼──> CloudWatch Logs
                 |   reglas: SLI, pérdidas CLP, alertas                                      |     /andysmotors/plataformas (30 d)
                 |        │            └──> puente_prometheus_cloudwatch.py ─────────────────┼──> /andysmotors/pagos (90 d)
                 |        ▼                    (PutMetricData, 1 lote/min)                   |         │ 8 filtros métricos
                 |  Grafana :3000                                                            |         ▼
                 |   1 Infraestructura · 2 Negocio · 3 Costos y Pérdidas                     |   Namespace AndysMotors ──> 4 alarmas ──> SNS andysmotors-alertas ──> correo soporte
                 +--------------------------------------------------------------------------+   Namespace AndysMotors/Negocio ──> dashboard unificado CloudWatch
```

**Por qué esta arquitectura** (y no otra):

- **Una sola EC2 `t3.medium`.** Es la recomendación del docente. Los 8 contenedores del caso más los 3 del monitoreo necesitan unos 4 GB de RAM, y con `t3.small` la instancia se queda sin memoria durante la simulación. En producción, Prometheus y Grafana irían en una instancia aparte para que una caída de la plataforma no deje ciega a la observabilidad. Así lo costeo en la proyección financiera (4.4).
- **Híbrida: Prometheus/Grafana + CloudWatch.** Cada herramienta hace lo que mejor hace. Prometheus calcula con precisión SLI, percentiles y pérdidas cada 15 s, sin costo por métrica. CloudWatch centraliza los logs fuera de la instancia (si la instancia muere, los logs sobreviven), entrega alarmas administradas y notifica por SNS sin servidores propios.
- **`network_mode: host` para el stack de monitoreo.** Prometheus llega a cada plataforma por `localhost:808X`, igual que en el Manual 1, sin depender del nombre de la red Docker del entorno del caso. node_exporter ve las interfaces y discos reales de la instancia. Los puertos 3000 y 9090 se protegen en el Security Group (solo mi IP).
- **Despliegue como código.** Todo se crea con [`infraestructura/desplegar.sh`](infraestructura/desplegar.sh) desde CloudShell, y la instancia se configura sola con [`user_data.sh`](infraestructura/user_data.sh). Los dashboards de Grafana se cargan por *provisioning* desde este repositorio. Es reproducible: lo desplegué en el Learner Lab [192188], lo eliminé con [`limpiar.sh`](infraestructura/limpiar.sh) y lo volví a crear sin cambios en el Learner Lab [183310] (cuenta 699653827761), donde corrí la simulación.

### 4.1 Métricas de infraestructura: *exporters* y PromQL

**Configuración** ([`prometheus/prometheus.yml`](prometheus/prometheus.yml), comentado línea por línea):

| Job | Targets | Qué aporta |
|---|---|---|
| `andys-plataformas` | `localhost:8081`-`8086` con etiqueta `capa` | Métricas RED y de negocio de las 6 plataformas (prom-client) |
| `haproxy` | `localhost:8404` | Exporter integrado de HAProxy: estado de backends y respuestas por código |
| `nodo-ec2` | `localhost:9100` | node_exporter: CPU, memoria, disco y red de la EC2. Se descartan con `metric_relabel_configs` las familias que no se usan |
| `prometheus` | `localhost:9090` | Autoobservación: series y muestras ingeridas |

*Scrape* cada 15 s y retención de **15 días o 5 GB** (lo que ocurra primero), definida en [`infraestructura/docker-compose.yml`](infraestructura/docker-compose.yml). Los 9 *targets* quedaron `UP`:

![Targets de Prometheus](evidencias/capturas/01_prometheus_targets.jpg)

Y durante el incidente, las alertas de Prometheus en estado *firing* (la de CPU nunca se activó):

![Alertas firing](evidencias/capturas/02_prometheus_alertas_firing.png)

**Reglas** ([`prometheus/reglas_andysmotors.yml`](prometheus/reglas_andysmotors.yml)): 27 reglas en cuatro grupos. Los SLI se precalculan (`andys:agenda_exito:ratio2m`, `andys:latencia_p95_segundos:2m`…), la pérdida se calcula en CLP por minuto y hay 8 alertas cuyo umbral es el SLO, no un valor observado.

**Consultas PromQL para aislar fallas** (detalle y criterio de optimización en [`prometheus/consultas_promql.md`](prometheus/consultas_promql.md)):

| # | Pregunta | Falla que aísla | Evidencia |
|---|---|---|---|
| Q1 | ¿Qué plataforma está lenta? `histogram_quantile(0.95, sum by (servicio, le) (rate(http_request_duration_seconds_bucket{route!~"/health\|/metrics"}[2m])))` | `db_lenta` | ![Q1](evidencias/capturas/promql_q1_latencia_p95.png) |
| Q2 | ¿La lentitud es nuestra o del proveedor? `histogram_quantile(0.95, sum by (le) (rate(dependencia_request_duration_seconds_bucket{destino="gateway-externo"}[2m])))` | `gateway_lento` | ![Q2](evidencias/capturas/promql_q2_proveedor.png) |
| Q3 | ¿Qué fracción de pagos falla y con qué código? (`group_left` por `status_code`) | `gateway_rechazos` | ![Q3](evidencias/capturas/promql_q3_pagos_codigo.png) |
| Q4 | ¿Se guardan los agendamientos? `sum(rate(agendamientos_solicitados_total[2m])) - sum(rate(agendamientos_confirmados_total[2m]))` | `agenda_silenciosa` | ![Q4](evidencias/capturas/promql_q4_brecha_agenda.png) |

### 4.2 Instrumentación y logs

**Logs centralizados (AC-4).** El CloudWatch Agent ([`cloudwatch/amazon-cloudwatch-agent.json`](cloudwatch/amazon-cloudwatch-agent.json), explicado en [`cloudwatch/LEEME_agente.md`](cloudwatch/LEEME_agente.md)) envía los seis archivos JSON de `/var/log/andysmotors/`:

- `/andysmotors/plataformas`, con **retención de 30 días** y un *log stream* por plataforma (web, stock, agenda, crm, gateway).
- `/andysmotors/pagos`, con **retención de 90 días** por trazabilidad de transacciones.

Es la política de retención del Escenario B de mi EP4. Corrige el hallazgo de esa evaluación: ningún log group queda en "nunca expira".

**De logs a métricas personalizadas.** Ocho filtros métricos ([`cloudwatch/filtros_metricos.json`](cloudwatch/filtros_metricos.json)) convierten eventos de log en métricas del namespace `AndysMotors`:

| Métrica | Patrón (resumen) | Uso |
|---|---|---|
| `AgendamientosSolicitados` | agenda + `peticion atendida` + `POST /api/agendamientos` | Denominador del SLI de Agenda |
| `AgendamientosDescartados` | `"agendamiento descartado sin persistir"` | Numerador de la falla silenciosa |
| `OportunidadesCreadas` / `OportunidadesHuerfanas` | `POST /api/oportunidades` 201 / `"oportunidad creada sin cliente asociado"` | SLI del CRM |
| `PagosProcesados` / `PagosFallidos` | `POST /api/pagos` / mismo con `status >= 400` | SLI de pagos |
| `PagosDuracionMs` | valor `$.duracion_ms` de cada pago | Latencia de pagos |
| `ErroresAplicacion` | `nivel = "error"` | Volumen de errores |

**Instrumentación propia: puente Prometheus → CloudWatch.** [`instrumentacion/puente_prometheus_cloudwatch.py`](instrumentacion/puente_prometheus_cloudwatch.py) corre como servicio systemd. Cada 60 s lee de Prometheus la tasa de éxito y la pérdida en CLP/min de agenda, CRM y pagos, y las publica en `AndysMotors/Negocio` con la dimensión `Plataforma` en **una sola llamada** `PutMetricData`. No tiene credenciales: usa el rol de la instancia. Las decisiones de costo (dimensión `Plataforma` en vez de `InstanceId`, lotes por minuto, resolución estándar) son las del Escenario B de mi EP4.

**Dashboard unificado de CloudWatch** (`AndysMotors-INC-2026-1114-Unificado`, definido en [`cloudwatch/dashboard_unificado.json`](cloudwatch/dashboard_unificado.json)): estado de las alarmas, métricas de los filtros, pérdida en CLP del puente, CPU/memoria/disco y cuatro consultas de Logs Insights: errores por plataforma y minuto, agendamientos descartados por sucursal, p95 por plataforma y la trazabilidad por `request_id`.

![Dashboard unificado de CloudWatch durante el incidente](evidencias/capturas/10_cloudwatch_dashboard_unificado.jpg)

Detalle de las consultas de Logs Insights (errores por plataforma y minuto, descartados por sucursal, p95 por plataforma y trazabilidad por `request_id`):

![Logs Insights en el dashboard unificado](evidencias/capturas/11_cloudwatch_logs_insights.jpg)

### 4.3 Alarmas y notificaciones

**Umbrales fundamentados en el SLO, no en lo observado.** El error de mi EP4 fue validar el umbral contra el mismo script que generaba los datos. Aquí cada umbral sale directamente del SLO y del presupuesto de error del rubro:

| Alarma CloudWatch (→ SNS `andysmotors-alertas`) | Métrica | Umbral y lógica | Por qué ese umbral |
|---|---|---|---|
| `AndysMotors-Agenda-NoPersiste` (crítica) | `100 × AgendamientosDescartados / AgendamientosSolicitados` (Metric Math, 1 min) | `> 1 %` en **2 de 3** minutos | SLO 99 % → tolerancia 1 %. Con presupuesto de 180 min/mes, detectar en ≤ 3 min consume < 2 % del presupuesto. "2 de 3" evita alertar por un descarte aislado sin esperar 3 minutos completos |
| `AndysMotors-CRM-OportunidadesHuerfanas` (alta) | `100 × OportunidadesHuerfanas / OportunidadesCreadas` | `> 1 %` en 2 de 3 minutos | SLO 99 % |
| `AndysMotors-Pagos-ExitoBajoSLO` (crítica) | `100 × PagosFallidos / PagosProcesados`, solo si hubo ≥ 5 pagos en el minuto | `> 10 %` en **3 de 3** minutos | SLO 90 %. El mínimo de 5 pagos evita que 1 rechazo en 2 intentos (50 %) dispare la alarma. El 4 % de rechazo normal queda muy por debajo del umbral |
| `AndysMotors-Pagos-Lentos` (alta) | promedio de `PagosDuracionMs` | `> 2.000 ms` en 2 de 3 minutos | SLO corporativo de latencia (2 s) |

**Ajuste a la alarma de pagos durante la prueba corta.** En la prueba previa (velocidad ×30) vi que el simulador, en operación normal, ya tiene cerca de un 8 % de pagos fallidos: un 4 % de rechazos normales, como dice el post-mortem, más errores del proveedor. Con unos 20 pagos por minuto, un solo minuto supera el 10 % por simple variación aleatoria. No cambié el umbral, que sigue siendo el SLO de 90 %. Lo que cambié fue cuánto tiempo debe sostenerse: **3 de 3 minutos** en CloudWatch y una ventana de **5 minutos** en la alerta de Prometheus (`andys:pagos_exito:ratio5m`). El ajuste quedó aplicado a las 01:24, antes de que comenzaran las fallas de pagos de la corrida completa.

Todas usan `TreatMissingData = notBreaching` (sin tráfico no hay falla de negocio) y notifican **también la recuperación** (`OKActions`), para que soporte sepa cuándo cerrar. Al ser razones y no conteos, el umbral sigue siendo válido aunque el tráfico crezca 10 veces. Así no queda en ALARM permanente al escalar, como pasaba con la alarma de la EP4.

**Alertas de Prometheus** (en Grafana aparecen como anotaciones rojas): `AgendaConfirmacionBajoSLO`, `CRMVinculacionBajoSLO`, `PagosExitoBajoSLO`, `ProveedorPagosLento`, `LatenciaP95SobreObjetivoInterno` (1 s), `LatenciaP95SobreSLO` (2 s), `PlataformaSinMetricas` y `CPUInstanciaAlta`. Prometheus detecta antes que CloudWatch, porque evalúa cada 15 s y no depende del envío de logs. CloudWatch, en cambio, es el canal de notificación administrado.

**Evidencias de la notificación:**

![Alarma en estado ALARM](evidencias/alarmas_sns/alarma_en_alarm.png)
![Correo de SNS recibido por soporte](evidencias/alarmas_sns/alerta_correo.jpg)

El correo llegó a las 01:20:47, el mismo segundo en que la alarma pasó a `ALARM`. Las otras tres alarmas también notificaron (y avisaron la recuperación con `OK`).

**Trazabilidad completa de la métrica personalizada (Agenda, corrida completa).** Este es el recorrido de un dato, desde la línea de log hasta el correo, con la hora de cada paso:

| Paso | Qué ocurre | Hora | Evidencia |
|---|---|---|---|
| 1. Origen | Agenda escribe en su log JSON `"mensaje":"agendamiento descartado sin persistir"`, con `request_id`, cliente y sucursal. El CloudWatch Agent lo envía al log group `/andysmotors/plataformas` | primer evento 01:18:07 | [1_log_origen_agenda.png](evidencias/trazabilidad/1_log_origen_agenda.png) |
| 2. Filtro métrico | El filtro `agenda-descartados` (`{ $.mensaje = "agendamiento descartado sin persistir" }`) suma 1 a `AndysMotors/AgendamientosDescartados` por cada línea | continuo | [2_filtro_metrico_agenda.png](evidencias/trazabilidad/2_filtro_metrico_agenda.png) |
| 3. Métrica personalizada | `AgendamientosDescartados` pasa de 0 a igualar a `AgendamientosSolicitados`: se descarta todo lo que se pide | minuto 01:18 en adelante | [3_metrica_personalizada_agenda.png](evidencias/trazabilidad/3_metrica_personalizada_agenda.png) |
| 4. Alarma | Metric Math `100 × descartados / solicitados` supera el 1 % en 2 de 3 minutos: la alarma pasa de `OK` a `ALARM` y ejecuta la acción SNS | 01:20:47 | [4_alarma_historial_sns.png](evidencias/trazabilidad/4_alarma_historial_sns.png) |
| 5. Notificación | SNS `andysmotors-alertas` entrega el correo a soporte. Cuando la falla se apaga, la alarma vuelve a `OK` y avisa de nuevo | 01:20:47 (recuperación 02:07:47) | [alerta_correo.jpg](evidencias/alarmas_sns/alerta_correo.jpg) |

![1. Línea de log de origen en CloudWatch Logs (Logs Insights)](evidencias/trazabilidad/1_log_origen_agenda.png)
![2. Filtro métrico que convierte la línea en métrica](evidencias/trazabilidad/2_filtro_metrico_agenda.png)
![3. Métrica personalizada: solicitados vs. descartados por minuto](evidencias/trazabilidad/3_metrica_personalizada_agenda.png)
![4. Historial de la alarma: OK → ALARM y acción SNS ejecutada](evidencias/trazabilidad/4_alarma_historial_sns.png)

El historial también muestra los disparos de la prueba corta (00:57:47 → 01:07:47), que confirmaron la cadena antes de la corrida completa.

**Tiempos de detección medidos** (bitácora vs. primer disparo):

Corrida completa del simulador (`--velocidad 6`) el 11-12-2026, de 01:06:07 a 02:06 (hora de Chile), en el Learner Lab [183310]. Hora de encendido según la [bitácora](evidencias/bitacora/bitacora_incidente_20261211-010607.csv). Hora de la alerta según la historia de `ALERTS` en Prometheus y de la alarma según `describe-alarm-history` de CloudWatch:

| Falla (escenario) | Encendida | Primera señal en Grafana (alerta *pending*) | Alerta Prometheus (*firing*) | Alarma CloudWatch → correo SNS | Volvió a `OK` tras apagarla |
|---|---|---|---|---|---|
| `agenda_silenciosa` | 01:18:07 | 01:18:45 (**+38 s**) | 01:20:45 (+2 min 38 s) | `Agenda-NoPersiste` 01:20:47 (**+2 min 40 s**) | 3 min 20 s |
| `db_lenta` | 01:26:57 | 01:27:45 (**+48 s**, p95 de pagos > 1 s) | 01:30:45 (+3 min 48 s) | — (sin alarma de CloudWatch, ver conclusiones) | — |
| `gateway_lento` | 01:32:47 | 01:33:15 (**+28 s**) | 01:35:15 (+2 min 28 s) | `Pagos-Lentos` 01:35:49 (**+3 min 02 s**) | 2 min 52 s |
| `crm_huerfano` | 01:37:47 | 01:38:30 (**+43 s**) | 01:40:30 (+2 min 43 s) | `CRM-OportunidadesHuerfanas` 01:39:32 (**+1 min 45 s**) | 2 min 35 s |
| `gateway_rechazos` | 01:41:07 | 01:42:15 (**+1 min 08 s**) | 01:43:15 (+2 min 08 s) | `Pagos-ExitoBajoSLO` 01:44:08 (**+3 min 01 s**) | 1 min 41 s |

En la simulación, el hito "DETECCIÓN: la sucursal Maipú reporta clientes sin agenda" ocurrió a las 01:49:27, **31 min 20 s después** de que la agenda dejara de guardar. Mi solución avisó por correo a los **2 min 40 s**. Como el detector mide en tiempo real y no en el reloj acelerado del simulador, en un incidente real eso significa pasar de un **MTTD de 3 h 08 min a unos 3 minutos** en las cuatro fallas de negocio.

Volúmenes que generó la simulación en la hora del incidente: 3.077 agendamientos pedidos y solo 404 guardados, 5.830 oportunidades creadas de las que 2.768 quedaron sin cliente, y 633 de 3.155 pagos fallidos. Son muchos más que en el post-mortem porque el generador comprime 6 horas en una y produce varias peticiones por segundo.

> La simulación se detuvo a los 3.600 s, justo después de apagar la última falla (02:04:27) y antes del hito de cierre (02:07:47). Coincide con el tiempo máximo de un comando SSM. No afecta las mediciones, pero lo corregí en [`simular.sh`](infraestructura/simular.sh) (`executionTimeout=7200`). Antes de la corrida completa hice una **prueba corta** (`--velocidad 30`, 00:53 a 01:05) en la que también se dispararon las cuatro alarmas.

### 4.4 Estrategia FinOps

**Etiquetado (AC-6).** Uso la misma taxonomía de mi EP4 ([`finops/taxonomia_etiquetas.json`](finops/taxonomia_etiquetas.json)): `Entorno`, `Responsable`, `CentroDeCostos`, `Proyecto` y `Plataforma`, con valores de una lista cerrada. `desplegar.sh` las aplica a **todos** los recursos que crea: instancia, volumen EBS, interfaz de red, Security Group, bucket S3 del kit, los dos log groups, el tópico SNS, las cuatro alarmas y el dashboard. `Plataforma` distingue lo compartido de lo que pertenece a agenda, CRM o pagos, para poder responder cuánto cuesta observar cada sistema.

![Auditoría de etiquetas](evidencias/capturas/20_etiquetas_auditoria.png)

**Presupuesto y alarma de costos (IL 4.3).** Además de alarmar sobre el negocio, se vigila el gasto de la propia observabilidad. `desplegar.sh` crea en AWS Budgets el presupuesto `AndysMotors-Observabilidad-Mensual`:

- **Límite:** USD 331,32 al mes, el costo proyectado más abajo.
- **Filtro:** la etiqueta `Proyecto = andysmotors-observabilidad`, así solo se cuenta lo de esta solución.
- **Avisos por correo:** uno cuando el gasto real supera el 80 % y otro cuando el pronóstico del mes supera el 100 %.

El presupuesto lleva las mismas 5 etiquetas que el resto de los recursos. Así un aumento de ingesta de logs (el componente más caro) se detecta en el mes en curso y no en la factura. En Learner Lab, la cuenta no puede activar etiquetas como *cost allocation tags*: AWS responde `AccessDeniedException: Linked account doesn't have access to cost allocation tags`. Por eso el filtro por etiqueta queda listo, pero solo empieza a contar en una cuenta real, donde la etiqueta se activa una vez en la cuenta de pagos.

![Presupuesto de AWS Budgets creado, con sus avisos y etiquetas](evidencias/capturas/21_presupuesto_aws_budgets.png)

**Proyección financiera (AC-7)** (detalle en [`finops/proyeccion_costos.md`](finops/proyeccion_costos.md)):

| Componente (producción) | USD/mes |
|---|---:|
| EC2 `t3.medium` dedicada a Prometheus + Grafana | 30,37 |
| EBS gp3 50 GB (TSDB) | 4,00 |
| CloudWatch Logs: ingesta (405 GB, EP4 B) | 202,50 |
| CloudWatch Logs: almacenamiento (30 d / 90 d pagos) | 17,01 |
| Métricas personalizadas (168) | 50,40 |
| API `PutMetricData` (lotes por minuto) | 13,14 |
| Dashboards de CloudWatch (4) | 12,00 |
| Alarmas (19) | 1,90 |
| SNS correo, Grafana OSS, Prometheus | 0,00 |
| **Total** | **331,32** |

Al año: **USD 3.975,84 ≈ CLP 3.777.048**.

**Costo-beneficio con los datos del post-mortem.** La pérdida de cada falla crece con el tiempo que pasa expuesta. Con la detección medida (unos 3 minutos), y suponiendo que después el equipo tarda lo mismo que el 14 de noviembre en declarar el Nivel 1 (15 min) y en mitigar cada falla, la exposición queda así:

| Pérdida (post-mortem 4.3) | Ventana real | Exposición con mi solución (3 + 15 + mitigación) | Pérdida estimada | Pérdida evitada |
|---|---|---|---:|---:|
| Agenda: CLP 76.083.840 | 278 min | 3 + 15 + 75 = 93 min (33,5 %) | CLP 25.452.508 | **CLP 50.631.332** |
| CRM: CLP 12.121.200 | 145 min | 3 + 15 + 60 = 78 min (53,8 %) | CLP 6.520.370 | **CLP 5.600.830** |
| Pagos: CLP 53.213.400 | 160 min | 3 + 15 + 45 = 63 min (39,4 %) | CLP 20.952.776 | **CLP 32.260.624** |
| Recontacto y compensación: CLP 12.600.000 | proporcional a Agenda | 33,5 % | CLP 4.215.108 | **CLP 8.384.892** |
| **Total** | | | | **CLP 96.877.679 (62,6 %) ≈ USD 102.000** |

Es una estimación conservadora: supone que, aun avisados a los 3 minutos, el equipo demora lo mismo que ese día en mitigar. Aun así, **un solo incidente evitado devuelve 25,6 veces el costo anual** de la plataforma (CLP 3.777.048). Visto al revés: con la pérdida de agenda del post-mortem (CLP 273.683 por minuto de falla), un mes de observabilidad (CLP 314.754) se paga con **1 minuto y 9 segundos** de detección más temprana.

**Costo real del laboratorio.** La corrida ingirió 34,5 MB en CloudWatch Logs (33,2 MB en plataformas y 1,3 MB en pagos), unos USD 0,02. La instancia `t3.medium`, por ~4 horas, costó cerca de USD 0,17.

### 4.5 Evidencias dinámicas: los tres dashboards reaccionando al incidente

Los tres dashboards están en [`grafana/dashboards/`](grafana/dashboards/) y se cargan solos por *provisioning*. Cada uno tiene más de 3 paneles con distintos tipos de visualización, títulos con unidades, ejes rotulados y semáforo según los SLO.

| Dashboard | Audiencia y lenguaje | Paneles (tipo) | Semáforo |
|---|---|---|---|
| **1. Infraestructura (SRE)** | Técnico | CPU, memoria y disco (gauge) · targets UP (stat) · red (series) · p95 por plataforma y del proveedor (series con bandas) · disponibilidad (bar gauge) · req/s (series apiladas) · errores por código (barras) · backends HAProxy (state timeline) | p95: verde < 1 s, amarillo 1-2 s, rojo > 2 s · disponibilidad: rojo < 99 %, amarillo < 99,5 % |
| **2. Salud del negocio** | Ejecutivo ("de cada 100 visitas, cuántas quedan guardadas") | Tres indicadores clave (stat) · pedido vs. guardado (series) · visitas perdidas por sucursal (bar gauge) · pagos por resultado (donut) · monto cobrado (stat) · pagos por minuto (series apiladas) | rojo bajo el SLO (99 / 99 / 90), amarillo en la zona de presupuesto, verde arriba |
| **3. Costos y Pérdidas** | Gerencia general y Finanzas | Pérdida CLP/min ahora (stat) · acumulada en CLP y USD (stat) · pérdida por causa (series apiladas + donut) · costo de la observabilidad por componente (bar gauge) · costo mensual (stat) · incidente/costo anual (stat) · tiempo de pérdida que paga un mes de observabilidad (stat) · volumen real enviado a CloudWatch Logs (barras) | La pérdida acumulada se pone roja cuando supera el costo **anual** de la observabilidad |

**Cómo se grabaron.** El servicio *Grafana Image Renderer* corrió en la misma instancia, y el script [`grabar_evidencias.py`](infraestructura/grabar_evidencias.py) pidió una imagen de cada dashboard cada ~28 s durante toda la corrida, con el rango "inicio de la simulación → ahora". Es lo mismo que ve alguien con el dashboard abierto y refresco automático. Cada cuadro lleva la hora real y las fallas activas según la bitácora. Hay 119 cuadros por dashboard, entre las 01:15:22 y las 02:10:06. El GIF usa uno de cada 3 (uno de cada 4 en Infraestructura) para no superar los 4 MB, y el video MP4 incluye los 119.

> Efecto secundario que dejo explícito: el renderizador (Chromium sin pantalla) consume CPU. Por eso la CPU de la instancia sube de ~13 % a ~65 % desde las 01:11. Ninguna de las cinco fallas mueve la CPU, y la alerta `CPUInstanciaAlta` (> 80 %) nunca se activó.

**Dashboard de Infraestructura.** Pasa de verde a rojo con `db_lenta` (01:27) y `gateway_lento` (01:33): la p95 de pagos y del proveedor sube a ~9,6 s, la de web a ~2 s y la de stock y CRM a ~0,96 s. Agenda sigue en ~5 ms y los backends de HAProxy siguen todos `UP`. [Video completo (MP4)](evidencias/dashboards_dinamicos/infraestructura.mp4)

![Infraestructura](evidencias/dashboards_dinamicos/infraestructura.gif)

**Dashboard de Negocio.** A las 01:19 la línea verde ("guardadas") cae a cero mientras la azul ("pedidas") sigue subiendo. "Visitas agendadas que quedan guardadas" pasa a 0 % en rojo, y lo mismo ocurre con las oportunidades a las 01:38. Todo vuelve a verde tras cada rollback. [Video completo (MP4)](evidencias/dashboards_dinamicos/negocio.mp4)

![Negocio](evidencias/dashboards_dinamicos/negocio.gif)

**Dashboard de Costos y Pérdidas.** La pérdida por minuto sube con cada falla (agenda ~70 %, CRM ~25 %, pagos ~5 % a las 01:45) y cae a cero con las mitigaciones. Los montos de la simulación son mayores que los reales porque el simulador comprime el tiempo y genera más tráfico. El patrón es el mismo. [Video completo (MP4)](evidencias/dashboards_dinamicos/costos_finops.mp4)

![Costos](evidencias/dashboards_dinamicos/costos_finops.gif)

Captura fija de los tres dashboards a las 01:45, con todas las fallas activas: [Infraestructura](evidencias/capturas/30_infraestructura_durante_incidente.jpg) · [Negocio](evidencias/capturas/30_negocio_durante_incidente.jpg) · [Costos](evidencias/capturas/30_costos_finops_durante_incidente.jpg).

## 5. Conclusiones

**La observabilidad implementada cambia la pregunta de "¿está vivo el servidor?" a "¿está ocurriendo lo que el negocio espera?".** El 14 de noviembre todas las señales técnicas estaban verdes mientras la agenda perdía el 100 % de lo que recibía. En la simulación, esa misma falla se vio en Grafana a los 38 segundos y llegó por correo a soporte a los 2 minutos y 40 segundos, sin que la CPU, los códigos HTTP ni HAProxy cambiaran. La métrica que lo detectó (agendamientos guardados frente a pedidos) existía desde antes del incidente. Lo que faltaba era recolectarla, compararla con un SLO y alertarla.

**Las cuatro fallas de negocio se detectaron en menos de 3 minutos y medio, y la quinta (`db_lenta`) en menos de 4 en Prometheus.** Pasar de 3 h 08 min a unos 3 minutos de MTTD habría evitado, según la estimación de la sección 4.4, alrededor de CLP 96,9 millones del incidente (62,6 %). La plataforma cuesta CLP 3,78 millones al año. La relación costo-beneficio no depende de supuestos optimistas: basta con evitar el 2,4 % de un incidente como este para pagar el año.

**Cada herramienta cumple un rol.** Prometheus y Grafana calculan y muestran el negocio con detalle y sin costo por métrica. CloudWatch guarda los logs fuera del servidor, permite seguir una transacción por `request_id` y notifica sin servidores propios. Los umbrales salen de mis SLO (99 / 99 / 90 % y 1 s / 2 s), no de lo que mostró la simulación. Por eso siguen siendo válidos si el tráfico crece.

**Lo que aprendí y dejaría como siguiente paso:**

1. `db_lenta` solo quedó cubierta por Prometheus. Agregaría en CloudWatch una alarma de latencia por plataforma, con un filtro métrico sobre `duracion_ms`, para que también llegue por SNS.
2. El simulador tiene ~8 % de pagos fallidos en operación normal, el doble del 4 % del post-mortem. Por eso la pérdida de pagos del dashboard no queda en cero ni siquiera sin fallas. Antes de producción conviene revisar con el proveedor cuál es la tasa normal real y recalibrar ese parámetro.
3. En producción separaría Prometheus y Grafana en su propia instancia (ya está costeada). Así una falla de la plataforma no deja ciega a la observabilidad.
4. Las acciones de proceso del post-mortem (AC-8 a AC-10) siguen siendo necesarias. La observabilidad no evita que una versión defectuosa llegue a producción, pero hace que se note en minutos y no en horas.

## 6. Estructura del repositorio y cómo reproducirlo

```text
andysmotors-observabilidad-eft/
├── README.md                          ← este informe
├── presentacion/                      ← PowerPoint de la defensa ejecutiva (13 diapositivas)
├── infraestructura/
│   ├── desplegar.sh                   ← crea todo desde CloudShell (logs, filtros, SNS, alarmas, S3, SG, EC2, dashboard, tags)
│   ├── user_data.sh                   ← arranque de la EC2 (caso del docente + stack + agente + puente)
│   ├── docker-compose.yml             ← Prometheus, node_exporter y Grafana (comentado)
│   ├── simular.sh                     ← lanza y sigue la simulación por SSM
│   └── limpiar.sh                     ← elimina todo al terminar
├── prometheus/
│   ├── prometheus.yml                 ← targets y orígenes (comentado)
│   ├── reglas_andysmotors.yml         ← SLI, pérdidas en CLP y alertas (comentado)
│   └── consultas_promql.md            ← consultas de aislamiento de fallas
├── grafana/
│   ├── provisioning/                  ← datasources (Prometheus y CloudWatch) y proveedor de dashboards
│   ├── dashboards/                    ← 01_infraestructura · 02_negocio · 03_costos_perdidas (JSON)
│   └── LEEME_dashboards.md            ← paneles, unidades y semáforos de cada dashboard
├── cloudwatch/
│   ├── LEEME_filtros_alarmas_dashboard.md ← explicación campo por campo de los JSON
│   ├── amazon-cloudwatch-agent.json   ← agente (explicado en LEEME_agente.md)
│   ├── filtros_metricos.json          ← 8 filtros → namespace AndysMotors
│   ├── alarmas/                       ← 4 alarmas (Metric Math) → SNS
│   └── dashboard_unificado.json       ← dashboard de CloudWatch
├── instrumentacion/
│   └── puente_prometheus_cloudwatch.py
├── finops/
│   ├── taxonomia_etiquetas.json
│   └── proyeccion_costos.md
└── evidencias/
    ├── dashboards_dinamicos/          ← infraestructura.gif · negocio.gif · costos_finops.gif
    ├── alarmas_sns/                   ← alarma en ALARM y correo recibido
    ├── trazabilidad/                  ← log → filtro → métrica → alarma (secuencia de Agenda)
    ├── capturas/                      ← Prometheus, PromQL, CloudWatch, etiquetas
    └── bitacora/                      ← bitácora CSV del simulador y tiempos de detección
```

**Reproducir** (AWS CloudShell, us-east-1, dentro del Learner Lab):

```bash
git clone https://github.com/katalinaino/andysmotors-observabilidad-eft.git
cd andysmotors-observabilidad-eft
bash infraestructura/desplegar.sh <correo-de-soporte> <ip-publica-de-soporte>
# confirmar la suscripción SNS en el correo, esperar ~6 min y luego:
bash infraestructura/simular.sh verificar
bash infraestructura/simular.sh iniciar 6        # ~62 min
bash infraestructura/simular.sh bitacora
bash infraestructura/limpiar.sh                  # al terminar
```
