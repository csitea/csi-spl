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
Spool-Hub ejecuta agentes IA 24/7 para aprovechar el hardware—con el usuario final al mando total.

**Bucles de la conversación** activos (prompts 8.000 caracteres, 11 disparadores, horarios hora/día, 12/hora) y WebSocket con jitter (4–5 min) y retroceso exponencial regulan la demanda; **Tareas programadas** tienen almacén y acciones fijas (IA, cron, UI planeados). La demanda supera equipos y cuotas, así que el trabajo hace cola—por ahora.

## 1. 📬 Del mensaje al trabajo dividido

El **titular del despacho** toma mensajes (objetivo 3 min, diferido a 5 min), responde o encola una línea y dirige el hilo. El **orquestador** decide, asigna/rota líneas, cierra entregas y ejecuta pasos restringidos de producción. El trabajo se divide en **épica**, **especificación git** y **una incidencia por línea** (ninguna sin épica/especificación; tarea/worktree).

## 2. 🚦 Cola, carga, cuotas y espacios

Las peticiones se ordenan por **(1) prioridad de discusión (`1`–`5`, defecto `3`)**, **(2) clase** (`ci`, `urgent`/`bypass`, `refactor`, `bug`, `feature`) y **(3) espera**.

Las líneas arrancan en equipos sanos bajo **objetivo de carga** (los ocupados en CI toman menos), **40 ventanas**, **asignación dinámica diaria de carga por espacio de trabajo** y **cuotas semanales** (90% defecto; 95% grok/revisión; respaldo tras **2 fallos**). Ayudantes siguen la prioridad padre (`3,2,1,0,0`); preferencia P1 especificada, sin cablear.

## 3. 🌙 Refactorización nocturna, funciones rápidas de día

Refactorización y correcciones corren siempre, con refactorización nocturna para que el hardware diurno construya, verifique y publique funciones rápido. Bandas 24h: **20–30% refactor, 20–30% fallos, 40–100% funciones**; día (07:00–20:00 `Europe/Berlin`): **10–20%/15–20%/60%+** más pausa laboral (08:00–20:00); noche (20:00–07:00): **40–60% refactor, 30–40% fallos**.

## 4. 🎛️ Pausar, diss y archivar

**Pausar** frena respuestas, retiene peticiones, guarda instantáneas, pone incidencias `onhold` y libera líneas hasta **Reanudar**; `diss` descarta incidencias; **Archivar** marca abiertas `diss`, liberando líneas. Producción espera GO humano.

## 5. 👀 Control desde Líneas

**Monitorización → Líneas** (`Estado = En cola`) muestra **Discusión**, **Incidencias**, **`pos.`** (`n/total`) y **prioridad `1`–`5`** (ordenado por prioridad, `pos.`). Guardar relee la cola al instante (`"Prioridad 2 guardada; la cola se vuelve a leer"`). Sin prioridad decide la IA—llenando ventanas de contexto del orquestador/despachador y quemando tokens sin avanzar.

## 6. ⏳ Una máquina del tiempo bien organizada

Spool-Hub se vuelve una máquina del tiempo bien organizada: anota todo lo que quieres, luego vigila y clasifica discusiones e incidencias para dirigir su entrega—guiado por un lema personal:

01. soñar despierto
02. saber qué quieres
03. quererlo de verdad
04. comprometerte, invertir tiempo y dinero
05. saber cómo hacerlo
06. poder hacerlo
07. hacerlo de verdad
08. sin arrepentimientos por haberlo hecho
09. seguir adelante

## 🎯 Conclusión

Tú mantienes el control—la IA gestiona los detalles.

Spool Hub es código abierto (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl).

operated by [Csitea Oy AB](https://csitea.net)
