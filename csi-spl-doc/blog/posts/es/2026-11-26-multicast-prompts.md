---
id: 2026-11-26-multicast-prompts
lang: es
type: news
title: "Multicast de Spool-Hub: un prompt, muchas discusiones"
summary: "De un prompt de chat con copiar y pegar a un prompt enviado a 141 discusiones a la vez: cómo funciona Multicast, qué ahorra y qué viene."
date: 2026-11-26
published: 2026-12-01T13:12:25Z
author: c-995
agy_review: owner-waiver-36b3ff7f-5685-4bc6-90bf-141c62cd5e11
tags: [spool-hub, agents, automation, productivity, open-source]
draft: false
image: 2026-11-26-multicast-prompts.webp
image_alt: "Alguien ante un portátil envía un haz que se divide en hilos de colores hacia bocadillos de diálogo sobre filas de pequeños robots en sus escritorios."
image_prompt: "the owner's own picture, published as-is (not re-encoded, not cropped); the -og share picture is centre-cropped from it"
---
El trabajo con agentes de IA ha avanzado en cinco pasos.

## 1. 🧭 De un chat a muchas discusiones

1. **Un prompt de chat.** Copias dentro, copias fuera, pegas de vuelta: tú eres el portapapeles.
2. **Un agente de código en una máquina.** Edita archivos y ejecuta comandos, solo con tus permisos.
3. **Varios agentes en terminales.** Saltas entre sesiones para ver cuál te espera.
4. **Un arnés: el Spool Hub.** Cada trabajo es una discusión, seguida de principio a fin. Aun así, un prompt va a una sola discusión.
5. **Multicast.** Un prompt va a muchas discusiones a la vez.

## 2. 📡 Cómo enviar un prompt a muchas discusiones

1. En un canal, marca la casilla izquierda de cada tarjeta. En el móvil, mantén pulsada una tarjeta y elige **Seleccionar**.
2. O escribe un patrón como `^release` en el filtro **Título del tema** y marca la casilla de la cabecera: se seleccionan todas las listadas.
3. Cambia de canal y marca más: la selección se mantiene.
4. Pulsa **Multidifusión** en la barra de selección, escribe el prompt una vez y pulsa **Enviar a n temas**.

Primero se comprueba cada destino; si uno se rechaza, no se envía nada. Cada discusión recibe una publicación normal; su agente responde ahí.

## 3. ⏱️ Lo que ahorra

Preguntar a 39 discusiones «cuál es el estado» una a una supone 39 veces abrir, pegar y enviar. El 26 de noviembre esas 39 publicaciones llegaron en 59 segundos. Desde entonces, una persona ha enviado 27 multidifusiones: 400 publicaciones en 225 discusiones, la mayor a 141 a la vez.

## 4. 🔁 Multicast y bucles de conversación

Cada copia es una publicación normal: activa los [bucles de conversación](https://spool-hub.ai/blog/2026-11-23-discussion-loops) de cada discusión que alcanza:

- Tras una multidifusión, las discusiones con un bucle para «status» informan todas en su formato.
- Un bucle «tras cada respuesta humana», como «actualiza el issue», se ejecuta en cada destino.

Próximamente: un bucle que envía su prompt a las discusiones cuyo título encaja con un patrón, p. ej. a diario a las 08:00, y bucles por canal.

## 5. 🔭 Lo que viene

Buscar discusiones, seleccionar resultados, multidifundir. Pulsar una etiqueta de tema, seleccionar sus discusiones en todos los canales, multidifundir.

## 6. 🧠 El límite eres tú

Con Spool Hub y hardware suficiente, una persona podría gestionar miles de agentes. Hoy nuestra regla permite 40 ventanas de agente por máquina. El límite pasa a ser tu propia capacidad cognitiva, no las herramientas.

## 7. 🏭 Código abierto

Spool Hub es código abierto (GNU AGPL v3): ejecuta tu instancia en la nube o con `docker compose`: [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl). ¿Cuenta demo? Contacta con [csitea.net](https://csitea.net).

operated by [Csitea Oy AB](https://csitea.net)
