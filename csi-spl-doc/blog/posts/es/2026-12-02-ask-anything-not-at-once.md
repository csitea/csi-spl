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

Objetivo: 110 commits de trunk/día (promedio de 7 días).

| Día UTC | Confirmaciones |
|---|---|
| 12-13 | 35 |
| 12-14 | 53 |
| 12-15 | 84 |
| 12-16 | 74 |
| 12-17 | **145** |
| 12-18 (hasta las 11:16) | 39 |
| 7 días / 24 horas | 555 (**79,3/día**) / 159 |

Contado mediante `git rev-list --count --since=<start> --until=<end> origin/master` (sin fusiones): 141/día (13-27 de noviembre), 63/día (4-16 de diciembre).

## ¿Quién realiza las entregas?

**Carril** (una tarea: construir, probar, aterrizar, salir), **Despachador** (respuestas/colas), **Orquestador** (coloca/cierra), **Revisor** (otro proveedor; sin PASS, sin aterrizaje).

## Ralentizar, congelar, volver

Las naves de aterrizaje paralelas competían por los espacios en las puertas y descartaban comprobaciones obsoletas; la serialización solucionó el problema y luego puso las cajas en cola. El 17 de diciembre, "PRIO-01 primero" bloqueó las prioridades más bajas, congelando 50 de los 53 elementos en cola.

Una transacción aumentó las prioridades abiertas en +1 (manteniendo 5 en 5), liberando la prioridad 1; `do_spl_unstuck_the_queue` (SPL-8403) automatiza esto. Las cajas ahora llegan por turno, requieren CPU/RAM libres y se rebasean cada 5 min, alcanzando 145 commits el 17 de diciembre. Los cambios grandes (>300 líneas o P1) dividirán la revisión de código y las pruebas ( `SPL-8408` ). **Monitoring → Lanes** muestra la cola.

## Automejora recursiva

La auto-mejora recursiva significa que un sistema mejora el proceso que lo mejora a él: los agentes modifican el código, las indicaciones, las reglas, las puertas y el flujo de revisión de la flota para que los cambios posteriores se implementen de forma más rápida y segura.

Medido en `origin/master` en `2026-12-23T08:33Z` durante 7 días ( `2026-12-16` a `2026-12-23` , `git rev-list --no-merges --count` ): **499 de 782** commits (**63,8%**) cambiaron la maquinaria de la flota ( `csi-spl-orc/` , `.github/workflows/` , `csi-spl-iac/src/bash/run/check-pre-push*` ), frente a **151** (**19,3%**) para el código del producto ( `csi-spl-api/` , `csi-spl-wui/` , `csi-spl-rdb/` ). Bucles cerrados: `db0386e3fb` omite la re-gateación cuando los commits intermedios no comparten ruta; `1f30f2044a` mantiene una ranura de puerta en todas las partes; `76124c21a7` omite la verificación e2e del navegador cuando las entradas de la interfaz web no se modifican. La producción se recuperó de 63/día (del 4 al 16 de diciembre) a 145 el 17 de diciembre y a 111,7/día entre el 16 y el 23 de diciembre.

Límite: el sistema no elige sus objetivos; el propietario establece la dirección y la aprueba.

Spool Hub es de código abierto (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl ](https://github.com/csitea/csi-spl) , operado por [Csitea Oy AB ](https://csitea.net) .
