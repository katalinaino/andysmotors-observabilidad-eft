# Proyección financiera de la plataforma de observabilidad (AC-7)

Supuestos generales: región us-east-1, precios de lista bajo demanda, 730 horas por mes y tipo de cambio de 1 USD = CLP 950 (el del post-mortem). Los volúmenes de CloudWatch del entorno productivo salen del **Escenario B optimizado de mi EP4** (30 instancias, 5 plataformas). Así esta proyección es coherente con lo que ya se aprobó en la auditoría FinOps y no se recalcula con otros supuestos.

## 1. Costo mensual por componente (producción)

| # | Componente | Cálculo | USD/mes |
|---|---|---|---:|
| 1 | EC2 `t3.medium` dedicada a Prometheus + Grafana | 0,0416 USD/h × 730 h | 30,37 |
| 2 | EBS gp3 50 GB para el TSDB de Prometheus (15 días o 5 GB) | 50 GB × 0,08 USD | 4,00 |
| 3 | CloudWatch Logs, ingesta | 405 GB/mes (EP4 B, nivel INFO) × 0,50 USD/GB | 202,50 |
| 4 | CloudWatch Logs, almacenamiento (mes 12) | 567 GB (30 días; 90 días en pagos) × 0,03 USD/GB | 17,01 |
| 5 | Métricas personalizadas | 160 (EP4 B) + 8 de los filtros métricos de la EFT = 168 × 0,30 USD | 50,40 |
| 6 | Llamadas `PutMetricData` | 1.314.000 llamadas/mes (EP4 B, batch por minuto) × 0,01 USD/1.000 | 13,14 |
| 7 | Dashboards de CloudWatch | 4 (el unificado del incidente reemplaza uno de los 4 de la EP4) × 3 USD | 12,00 |
| 8 | Alarmas estándar | 15 (EP4 B) + 4 de negocio de la EFT = 19 × 0,10 USD | 1,90 |
| 9 | Amazon SNS por correo | primeras 1.000 notificaciones por correo gratis | 0,00 |
| | Grafana OSS y Prometheus | software libre, sin licencia | 0,00 |
| | **Total** | | **331,32** |

Al año: **USD 3.975,84 ≈ CLP 3.777.048**.

> El puente Prometheus → CloudWatch agrega 6 series (`TasaExitoNegocio` y `PerdidaEstimadaCLPporMinuto` × 3 plataformas). Ya están dentro de las 160 series del Escenario B, que reservó 20 métricas por plataforma.

## 2. Costo real del laboratorio

El entorno de la evaluación es una sola instancia `t3.medium` con todo (case + monitoreo), por eso es mucho más barato que producción:

| Recurso del laboratorio | Cálculo | USD |
|---|---|---:|
| EC2 `t3.medium` (~4 h de sesión) | 0,0416 × 4 | 0,17 |
| EBS gp3 30 GB (prorrateo de ~4 h) | 30 × 0,08 × 4/730 | 0,01 |
| CloudWatch Logs, ingesta | 0,0345 GB medidos (`AWS/Logs IncomingBytes`: 33,2 MB + 1,3 MB) × 0,50 | 0,02 |
| Métricas, alarmas y dashboard | prorrateo de 1 día | < 0,10 |

## 3. Pérdida del incidente frente al costo de observar

| Indicador | Valor |
|---|---:|
| Impacto directo del INC-2026-1114 (post-mortem 4.3) | CLP 154.843.440 |
| Costo anual de la plataforma de observabilidad | CLP 3.777.048 |
| **Un solo incidente equivale a** | **41,0 años de observabilidad** |
| Costo mensual de observar, expresado en pérdida del incidente | 0,20 % |

## 4. Pérdida evitable con la detección medida

Supuesto: la pérdida de cada falla es proporcional al tiempo de exposición. Con mi solución, la exposición es la detección medida (~3 min, la peor alarma de CloudWatch tardó 3 min 02 s), más los 15 min que tardó el equipo en declarar el Nivel 1, más lo que tardó cada mitigación después de la declaración según la línea de tiempo del post-mortem.

| Pérdida | Ventana original | Exposición nueva | Fracción | Pérdida evitada (CLP) |
|---|---:|---:|---:|---:|
| Agenda (272 × 279.720) | 278 min | 3 + 15 + 75 = 93 min | 33,5 % | 50.631.332 |
| CRM (65 × 186.480) | 145 min | 3 + 15 + 60 = 78 min | 53,8 % | 5.600.830 |
| Pagos (47 × 1.132.200) | 160 min | 3 + 15 + 45 = 63 min | 39,4 % | 32.260.624 |
| Recontacto + compensación (12.600.000) | proporcional a Agenda | | 33,5 % | 8.384.892 |
| **Total evitable por incidente** | | | | **96.877.679 (62,6 %)** |

- **Retorno:** CLP 96.877.679 / CLP 3.777.048 anuales = **25,6 veces** en un solo incidente.
- **Punto de equilibrio:** basta con evitar el **2,4 %** de un incidente como el INC-2026-1114 para pagar un año de observabilidad.
- **Por minuto:** la falla de Agenda costó CLP 273.683 por minuto (76.083.840 / 278). Un mes de observabilidad (CLP 314.754) equivale a **1 min 9 s** de esa falla.

## 5. Control del gasto: presupuesto en AWS Budgets

La proyección de la sección 2 se transforma en un control activo. `infraestructura/desplegar.sh` (paso 8) crea el presupuesto `AndysMotors-Observabilidad-Mensual`:

| Parámetro | Valor | Por qué |
|---|---|---|
| Límite | USD 331,32 al mes | Es el costo mensual proyectado de la observabilidad |
| Filtro | etiqueta `Proyecto = andysmotors-observabilidad` | Solo cuenta lo que pertenece a esta solución |
| Aviso 1 | gasto **real** > 80 % | Deja margen para actuar antes de pasarse, por ejemplo bajar el nivel de log de una plataforma ruidosa |
| Aviso 2 | gasto **pronosticado** > 100 % | Avisa a mitad de mes si la tendencia lleva a superar el límite |
| Etiquetas | las 5 de la taxonomía (`Plataforma = compartida`) | El presupuesto también queda atribuido |

Evidencia: [`evidencias/capturas/21_presupuesto_aws_budgets.png`](../evidencias/capturas/21_presupuesto_aws_budgets.png).

Limitación del laboratorio: la cuenta de Learner Lab no puede activar etiquetas como *cost allocation tags* (`AccessDeniedException: Linked account doesn't have access to cost allocation tags`). El filtro por etiqueta queda configurado, pero empieza a contar en una cuenta real, después de activar `Proyecto`, `Plataforma` y `CentroDeCostos` una vez en la cuenta de pagos.
