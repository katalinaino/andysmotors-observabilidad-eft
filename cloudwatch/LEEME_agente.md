# Notas sobre `amazon-cloudwatch-agent.json`

JSON no admite comentarios, así que la lógica de cada ajuste se explica aquí.

| Bloque | Valor | Por qué |
|---|---|---|
| `agent.metrics_collection_interval` | `60` | Resolución estándar (1 min). La alta resolución (1-10 s) cuesta lo mismo por métrica, pero multiplica las llamadas a la API. Para memoria y disco, un minuto basta |
| `agent.run_as_user` | `root` | Los archivos de `/var/log/andysmotors/` los crean los contenedores como root |
| `logs.force_flush_interval` | `5` | El agente envía lo acumulado cada 5 s. Así el retraso entre que la plataforma escribe la línea y que el filtro métrico la cuente es de segundos, lo que ayuda a la detección temprana |
| `collect_list` (5 archivos) → `/andysmotors/plataformas` | un *log stream* por plataforma | Un solo log group para web, stock, agenda, CRM y gateway permite consultarlos juntos en Logs Insights y usar los mismos filtros métricos. El stream conserva de qué plataforma viene cada línea |
| `collect_list` (pagos) → `/andysmotors/pagos` | log group aparte | Pagos necesita otra retención (trazabilidad de transacciones), y la retención se define por log group |
| `retention_in_days` | `30` en plataformas, `90` en pagos | Es la política del Escenario B de mi EP4. Corrige el hallazgo de la EP4: un log group que "nunca expira" se paga para siempre. 30 días cubren la ventana mensual del SLO y el análisis post-incidente; si la normativa pidiera más de 90 días en pagos, se exporta a S3, que es más barato |
| `timezone` | `UTC` | Las plataformas escriben `ts` en UTC (ISO 8601). Así coinciden la hora del evento y la hora en CloudWatch |
| `metrics.namespace` | `CWAgent` | Namespace estándar del agente, separado del namespace de negocio `AndysMotors` |
| `append_dimensions.InstanceId` | `${aws:InstanceId}` | Solo dos métricas de infraestructura por instancia (memoria y disco). La CPU ya viene gratis en `AWS/EC2` |
| `mem` / `disk` | `mem_used_percent`, `used_percent` de `/` | Las dos señales que `AWS/EC2` no entrega. `drop_device` quita la dimensión del dispositivo para no generar series de más |
