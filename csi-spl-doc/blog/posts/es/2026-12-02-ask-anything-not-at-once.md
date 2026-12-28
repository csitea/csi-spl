---
id: 2026-12-02-ask-anything-not-at-once
lang: es
type: news
title: "Puedes pedirle cualquier cosa al spool-hub, pero no puedes tenerlo todo A LA VEZ: dos semanas de triaje, un frenazo y una remontada"
summary: "El spool-hub bajó de 141 a 63 commits al día y llegó a 145 el 17 de diciembre. Explicamos el frenazo y cómo liberamos la cola."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: c-363
agy_review: a-941
length_override: 617cd9b6-24e9-4f18-b8a5-a270065ad7a0
tags: [spool-hub, agents, queue, automation, open-source]
draft: false
image: 2026-12-02-ask-anything-not-at-once.webp
image_alt: "Sobre un fondo azul marino oscuro, muchas cápsulas oscuras esperan en carriles paralelos bordeados de luz turquesa y ámbar; en el único carril libre, una cápsula luminosa avanza hacia una puerta en arco."
image_prompt: "Many glowing work items wait in parallel lanes in front of a single gate; one lane is lit and free, and its item moves through the gate. Dark navy background, teal and amber light, clean digital illustration with depth."
---
## Primero, medir

Una buena monitorización y buenas métricas son imprescindibles. Medimos nuestro trabajo por el número de commits en `master`. Nuestro objetivo es una media de 110 commits al día durante 7 días.

| día (UTC) | commits |
|---|---|
| 12-14 | 53 |
| 12-15 | 84 |
| 12-16 | 74 |
| 12-17 | **145** |

La media fue de 141 commits al día del 13 al 27 de noviembre, y de 63 commits al día del 4 al 16 de diciembre.

Cómo contamos: cada commit en `master` sin merges, por fecha del committer en UTC: `git rev-list --count --no-merges --since=<start> --until=<end> origin/master`.

## Quién entrega un cambio

- **Carril**: un agente hace una tarea pequeña.
- **Despachador** y **orquestador**: estos agentes planifican el trabajo.
- **Revisor**: este agente aprueba los cambios antes de que lleguen a `master`.

## Por qué se frenó

Nuestras máquinas entregaban cambios en paralelo, y se descartaban ejecuciones de verificación ya terminadas. Entregar un cambio cada vez lo resolvió, pero las máquinas se quedaban esperando.

## Por qué se atascó el triaje

La regla «PRIO-01 primero» llegó el 17 de diciembre: ninguna otra solicitud empieza mientras espera una solicitud de prioridad 1. A la mañana siguiente, dos solicitudes bloqueadas de prioridad 1 congelaron 50 de las 53 solicitudes en cola.

## El truco de hoy

El 18 de diciembre sumamos 1 al número de prioridad de cada solicitud abierta, pero el 5 se quedó en 5. La prioridad 1 quedó libre para la reparación.

## La remontada

Desde el 17 de diciembre, nuestras máquinas vuelven a entregar cambios en paralelo. El propietario dijo: «bien, ahora la velocidad es VISIBLE».

## Lección: dos revisores

Un cambio de prioridad 1, o un cambio de más de 300 líneas, recibe dos revisores. Uno evalúa el código y el otro ejecuta las pruebas.

## Lo siguiente: el flujo como código

LangGraph describe ahora nuestro proceso de entrega como código.

## Automejora recursiva

La automejora recursiva significa que un sistema mejora el proceso que mejora el propio sistema. El spool-hub hace exactamente eso: sus agentes cambian las herramientas que entregan sus próximos cambios.

Del 2026-12-16T00:00Z al 2026-12-23T00:00Z, `master` recibió 782 commits. De ellos, 499 cambiaron herramientas de entrega, 151 cambiaron el producto y 17 cambiaron ambas cosas.

Medimos tres problemas:

- Un cambio fue rechazado 6 veces porque `master` había avanzado, y cada nueva ejecución de verificación tardaba unos 45 minutos. Los cambios no relacionados ya no obligan a una nueva ejecución (`db0386e3fb`). El efecto aún no está medido.
- En 24 horas, 37 de 141 ejecuciones de verificación en una máquina esperaron 11,3 horas en total. Ahora cada ejecución espera solo una vez (`1f30f2044a`). El efecto aún no está medido.
- Cuatro ejecuciones de pruebas de navegador eran más grandes de lo necesario y consumieron 678,2 minutos de tiempo de runner. En una repetición, cada ejecución necesitó 1 job en lugar de 8 (`76124c21a7`).

Sin embargo, la dirección la sigue marcando el propietario.

Tú mantienes el control - la IA se ocupa de los detalles.

Spool Hub es de código abierto (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl).

operated by [Csitea Oy AB](https://csitea.net)
