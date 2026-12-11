# Explicación de los dashboards de Grafana (JSON)

Grafana los carga solo al arrancar gracias a `provisioning/dashboards/dashboards.yml`, que apunta a esta carpeta. El JSON no admite comentarios. Por eso cada panel lleva su explicación en el campo `description`, que en Grafana aparece en el ícono ⓘ junto al título. Aquí se resume la lógica de cada uno.

Campos que se repiten en cada panel:

| Campo | Qué hace |
|---|---|
| `type` | Tipo de visualización (`stat`, `gauge`, `timeseries`, `bargauge`, `piechart`, `state-timeline`). Cada dashboard combina al menos 4 tipos distintos. |
| `targets[].expr` | Consulta PromQL. Casi todas usan las reglas pre-calculadas de `prometheus/reglas_andysmotors.yml` (`andys:*`), para que el panel sea liviano. |
| `fieldConfig.defaults.unit` | Unidad de medida: `percent`, `s`, `reqps`, `Bps`, `currency:CLP`, `currencyUSD`. |
| `fieldConfig.defaults.thresholds` | Semáforo. Los cortes salen de los SLO (ver tablas). |
| `custom.axisLabel` | Etiqueta del eje Y en los gráficos de líneas. |
| `annotations` | Las alertas de Prometheus aparecen como franjas rojas sobre los gráficos (interruptor "Alertas Prometheus"). |

## 01 · Infraestructura (lenguaje técnico)

| Panel | Tipo | Unidad | Semáforo y por qué |
|---|---|---|---|
| CPU de la instancia | gauge | % | 70 amarillo / 80 rojo: era el único umbral que existía antes del incidente |
| Memoria usada | gauge | % | 75 / 90 |
| Disco raíz usado | gauge | % | 70 / 85: la TSDB de Prometheus crece hasta 5 GB |
| Targets de Prometheus arriba | stat | número | 9 verde; menos es rojo: un target caído deja un panel "verde por ausencia" |
| Red de la instancia | timeseries | bytes/s | — |
| Latencia p95 por plataforma | timeseries | s | 1 s amarillo (mi SLO) / 2 s rojo (SLO corporativo) |
| Latencia p95 del proveedor externo | timeseries | s | 1 / 2 s: separa "lento nuestro" de "lento del proveedor" |
| Disponibilidad técnica (no-5xx) | bargauge | % | 99 amarillo / 99,5 verde (SLO corporativo) |
| Peticiones por segundo | timeseries | req/s | — |
| Respuestas de error por código | timeseries | resp/s | — |
| Backends en HAProxy | state-timeline | UP/DOWN | rojo si un backend cae |

## 02 · Negocio (lenguaje ejecutivo)

| Panel | Tipo | Unidad | Semáforo y por qué |
|---|---|---|---|
| Visitas agendadas que quedan guardadas | stat | % | rojo bajo 99 % (mi SLO de Agenda) |
| Oportunidades asignadas a un cliente | stat | % | rojo bajo 99 % (mi SLO de CRM) |
| Reservas pagadas con éxito | stat | % | rojo bajo 90 % (mi SLO de Pagos) |
| Visitas pedidas vs. guardadas | timeseries | visitas/min | la línea punteada (pedidas) se separa de la verde (guardadas) con la falla silenciosa |
| Oportunidades creadas vs. asignadas | timeseries | oportunidades/min | igual que el anterior, para el CRM |
| Visitas no guardadas por sucursal | bargauge | visitas | 1 amarillo / 5 rojo |
| Pagos por resultado | piechart | pagos | aprobado / rechazado / error |
| Monto de reservas cobrado | stat | CLP | informativo |
| Pagos aprobados por minuto | stat | pagos/min | rojo si cae a 0 |
| Intentos de pago por resultado | timeseries | pagos/min | — |

## 03 · Costos y Pérdidas (lenguaje ejecutivo / FinOps)

| Panel | Tipo | Unidad | Semáforo y por qué |
|---|---|---|---|
| Pérdida estimada en este momento | stat | CLP/min | rojo sobre CLP 300.000/min: más de lo que cuesta un mes de observabilidad |
| Pérdida acumulada (CLP y USD) | stat | CLP / USD | rojo al superar el costo **anual** de la plataforma (CLP 3.777.048 / USD 3.975,84) |
| Pérdida por minuto según causa | timeseries | CLP/min | — |
| Pérdida acumulada por causa | piechart | CLP | — |
| Costo mensual por componente | bargauge | USD/mes | proyección de `finops/proyeccion_costos.md` |
| Costo total de la observabilidad | stat | USD/mes | — |
| Pérdida del incidente / costo anual | stat | veces | verde sobre 3×: la inversión se paga sola |
| Tiempo de pérdida que paga un mes | stat | s | cuántos segundos de la pérdida actual equivalen a un mes de observabilidad |
| Volumen enviado a CloudWatch Logs | timeseries | bytes/min | costo real del laboratorio |

Las pérdidas se calculan en Prometheus con los parámetros del post-mortem: margen CLP 1.332.000 y conversiones de 21 % en agenda, 14 % en CRM y 85 % en pagos (`reglas_andysmotors.yml`, grupo `andys-perdidas`).
