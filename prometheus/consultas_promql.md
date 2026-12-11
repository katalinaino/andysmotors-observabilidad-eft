# Consultas PromQL para aislar fallas de infraestructura

Estas consultas forman la base del dashboard de Infraestructura y de las alertas de `reglas_andysmotors.yml`. Cada una responde una pregunta concreta del post-mortem. La evidencia de cada consulta durante la simulación está en `evidencias/capturas/` (prefijo `promql_`).

Criterios de optimización que apliqué en todas:

- **Filtrar antes de agregar.** `route!~"/health|/metrics"` descarta los chequeos de HAProxy y los *scrapes* de Prometheus antes del `sum`. Así se agregan menos series y además el SLI no queda "maquillado" por miles de respuestas `200` de `/health`.
- **`sum by (...)` con solo las etiquetas necesarias.** El histograma tiene `method`, `route` y `status_code`. Para el percentil por plataforma solo se conservan `servicio` y `le`. Cada etiqueta de más multiplica las series que hay que procesar.
- **Ventana de `rate()` de 2 minutos.** Con *scrape* cada 15 s son 8 muestras. Es suficiente para que la curva no oscile y lo bastante corta para detectar en minutos.
- **Reglas de registro.** Las expresiones que usan varios paneles y alertas se precalculan una vez cada 15 s (`andys:*`). Grafana lee una serie ya agregada en vez de recalcular el histograma en cada refresco.

---

## Q1. ¿Qué plataforma está lenta? (aísla `db_lenta`)

```promql
histogram_quantile(
  0.95,
  sum by (servicio, le) (
    rate(http_request_duration_seconds_bucket{route!~"/health|/metrics"}[2m])
  )
)
```

Regla equivalente: `andys:latencia_p95_segundos:2m`.

Con `db_lenta`, la p95 de stock, CRM y pagos sube de ~5 ms a ~1 s y la del sitio web a ~2 s, porque el sitio espera a stock y a CRM en cadena. Agenda queda en ~4 ms porque, durante `agenda_silenciosa`, ni siquiera llega a la base de datos. **Esa diferencia ya es una pista de que Agenda no está escribiendo.** La CPU no cambia, así que esta consulta separa "base de datos lenta" de "instancia saturada", algo que la alarma `CPUUtilization > 80 %` del post-mortem no podía hacer.

Umbrales: 1 s (objetivo interno, mi SLO de la EP2) y 2 s (SLO corporativo).

## Q2. ¿La lentitud es nuestra o del proveedor? (aísla `gateway_lento`)

```promql
histogram_quantile(
  0.95,
  sum by (le) (
    rate(dependencia_request_duration_seconds_bucket{destino="gateway-externo"}[2m])
  )
)
```

Regla equivalente: `andys:proveedor_p95_segundos:2m`.

Mide la llamada **saliente** de Pagos hacia el proveedor externo, no la respuesta de Pagos al cliente. Si sube esta y la latencia propia de la base de datos (Q1 sin pagos) sigue normal, la falla está fuera de Andys Motors. En el incidente, el ticket de "pagos lentos" se trató como P3 durante una hora por no tener este dato. Pasa de ~0,47 s a ~7 s con `gateway_lento`.

## Q3. ¿Qué proporción de los pagos falla, y con qué código? (aísla `gateway_rechazos`)

```promql
  sum by (status_code) (
    rate(http_requests_total{servicio="pagos", route="/api/pagos", status_code=~"4..|5.."}[2m])
  )
/ ignoring (status_code) group_left
  sum (
    rate(http_requests_total{servicio="pagos", route="/api/pagos"}[2m])
  )
```

Devuelve, por código, la fracción de intentos de pago que terminó en error. `402` corresponde a los rechazos del antifraude del proveedor y `502` a errores del proveedor. Con `group_left` se divide cada código por el total sin perder la etiqueta. Lo normal es ~4 % de `402`; con `gateway_rechazos` sube a ~45 %. Un `402` no es un 5xx, así que la disponibilidad técnica sigue "verde". Por eso esta consulta es necesaria aparte.

## Q4. ¿Se están guardando los agendamientos? (falla silenciosa `agenda_silenciosa`)

```promql
  sum(rate(agendamientos_solicitados_total[2m]))
- sum(rate(agendamientos_confirmados_total[2m]))
```

Brecha entre lo pedido y lo guardado, en agendamientos por segundo. En operación normal es 0. Con `agenda_silenciosa` iguala a lo solicitado, porque no se guarda ninguno. **Es la única señal de esta falla:** la latencia, los códigos HTTP, la CPU y HAProxy siguen normales. La alerta `AgendaConfirmacionBajoSLO` usa la razón `confirmados / solicitados < 0,99`.

## Q5. ¿Qué plataforma empeoró más respecto de su línea base?

```promql
topk(3,
    andys:latencia_p95_segundos:2m
  / (andys:latencia_p95_segundos:2m offset 30m > 0)
)
```

Compara la p95 actual con la de hace 30 minutos y muestra las tres plataformas que más se degradaron. Es útil en la sala de crisis porque ordena por **cambio**, no por valor absoluto: el proveedor siempre es más lento que stock, pero lo relevante es quién se multiplicó.

## Q6. ¿Estamos perdiendo telemetría?

```promql
sum by (job) (up == 0)
```

Cuenta los *targets* caídos por job. Si una plataforma deja de exponer `/metrics`, los paneles de esa plataforma quedarían vacíos y en "verde por ausencia". La alerta `PlataformaSinMetricas` cubre ese caso.
