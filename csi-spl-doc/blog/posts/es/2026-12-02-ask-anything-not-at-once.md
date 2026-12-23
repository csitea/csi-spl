---
id: 2026-12-02-ask-anything-not-at-once
lang: es
type: news
title: "Puedes pedirle cualquier cosa a spool-hub, pero no puedes tenerlo todo A LA VEZ ... por ahora"
summary: "Spool-Hub ejecuta agentes de IA 24/7, pero los equipos y cuotas limitados ponen el trabajo en una cola prioritaria, bajo tu control total."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: a-930
agy_review: a-930
tags: [spool-hub, agents, queue, automation, open-source]
draft: true
---
## Medir primero

Objetivo: 110 commits /día (promedio de 7 días).

| Día UTC | commits |
|---|---|
| 12-13 | 35 |
| 12-14 | 53 |
| 12-15 | 84 |
| 12-16 | 74 |
| 12-17 | **145** |
| 12-18 (hasta las 11:16) | 39 |
| 7 días / 24 horas | 555 (**79,3/día**) / 159 |

Contado mediante `git rev-list --count --since=<start> --until=<end> origin/master` (sin fusiones): 141/día (13-27 de noviembre), 63/día (4-16 de diciembre).

## Quién realiza las entregas?

**Carril**(una tarea: construir, probar, aterrizar, salir),**Despachador**(respuestas/colas),**Orquestador**(coloca/cierra),**Revisor** (otro proveedor; sin PASS , sin aterrizaje).

## Ralentizar, congelar, volver

Las naves de aterrizaje paralelas luchaban por los espacios en las puertas y descartaban comprobaciones obsoletas; la serialización solucionó el problema y luego puso las cajas en cola. " PRIO-01 primero" aterrizó el 17 de diciembre; a la mañana siguiente, dos elementos bloqueados de prioridad 1 se congelaron en la cola (50/53).

El 18 de diciembre, una transacción aumentó las prioridades en +1 (5 se mantuvieron en 5), liberando la prioridad 1; `do_spl_unstuck_the_queue` ( SPL-8403 ) lo automatiza. Desde el 17 de diciembre, las cajas aterrizan por turnos con CPU/RAM libres y rebase de 5 minutos (145 commits el 17 de diciembre). Los cambios grandes (>300 líneas o P1 ) dividen la revisión y las pruebas (`SPL-8408`). **Monitoring → Lanes** lo muestra.

## Automejora recursiva

La auto-mejora recursiva consiste en mejorar el proceso que se mejora a sí mismo: los agentes actualizan el código de la flota, las indicaciones, las reglas, las puertas y las revisiones para que los cambios futuros se implementen de forma más rápida y segura.

Medido en `origin/master` (`2026-12-23T08:33Z`, 7 días `12-16` – `12-23`, `git rev-list --no-merges --count`): **499/782** commits (**63.8%**) cambiaron la maquinaria de la flota (`csi-spl-orc/`, `.github/workflows/`, `csi-spl-iac/src/bash/run/check-pre-push*`), frente a **151** (**19.3%**) código de producto (`csi-spl-api/`, `csi-spl-wui/`, `csi-spl-rdb/`).

Circuitos cerrados:
- `db0386e3fb` omite la re-revisión en movimientos maestros disjuntos (6 rechazos, ~45 min cada uno, n=1 ; después: aún no se ha medido).
- `1f30f2044a` mantiene una ranura de puerta en todas las partes (37/141 ejecuciones esperadas, 11,3 h/24 h; después: aún no se ha medido).
- `76124c21a7` omite el navegador e2e sin cambios WUI (4/12 ejecuciones de 8 fragmentos en 60 empujes, 678,2 runner-min; después: 4 rangos repetidos planifican 1 fragmento).

La producción se recuperó de 63 unidades diarias (del 4 al 16 de diciembre) a 145 (el 17 de diciembre) y a 111,7 unidades diarias (del 16 al 23 de diciembre).

Límite: el propietario establece los objetivos y los aprueba.

Spool Hub es de código abierto ( GNU AGPL v3 ): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl), operado por [Csitea Oy AB](https://csitea.net).
