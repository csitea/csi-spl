---
id: 2026-12-27-spool-hub-100-days-later
lang: es
type: news
title: "Spool Hub: del primer commit al desarrollo 24/7 en 100 días"
summary: "Un desarrollador, ~60 agentes de IA, 2-6 máquinas, 14.591 commits y desarrollo estable las 24 horas logrado en 100 días."
date: 2026-12-27
published: 2026-12-27T23:50:08Z
author: a-508
agy_review: a-609
length_override: a82465d2-3182-4d12-a335-36c4acb9b5bd
tags: [spool-hub, agents, engineering, open-source]
image: 2026-12-27-spool-hub-100-days-later.webp
image_alt: "Una infografía cuadrada azul oscuro titulada Spool-Hub: las personas en el centro, unidas por cuatro nodos de IA a un anillo exterior con los procesos arriba, el código fuente y la configuración sobre los lados, los binarios y los datos debajo de ellos, y el hardware abajo."
image_prompt: "the owner's own infographic, reused as-is (not re-encoded, not cropped)"
gallery: [2026-12-27-spool-hub-100-days-later-g1.webp, 2026-12-27-spool-hub-100-days-later-g2.webp, 2026-12-27-spool-hub-100-days-later-g3.webp]
gallery_alt: ["Tabla cyberpunk oscura estilo Matrix de los primeros 100 días de Spool Hub: 1 desarrollador, ~60 agentes, 2-6 máquinas, 600-1.200 EUR/mes, 14.591 commits, 145/día de media, 83 % de horas 24/7 en los últimos 30 días y 9.737 incidencias abiertas (6.792 resueltas).", "Gráfico circular oscuro estilo Matrix de 1,680,286 líneas de código en 10 lenguajes: Go 34.3 %, Bash 33.7 %, JavaScript 19.3 % y Vue 5.1 %, junto a TypeScript, Python, SQL, Terraform, CSS + HTML y Rust.", "Gráfico oscuro estilo Matrix que muestra un gráfico circular de 14,603 commits por tipo (fix 30.7 %, docs 24.7 %, feat 22.0 %, test 8.1 %, other 5.4 %, refactor 5.0 %, perf / ci / chore 4.1 %) y barras pareadas opened/done para incidencias bug, blocker, task y refactor / feature."]
draft: false
---
En 100 días, un desarrollador y una flota de agentes de IA construyeron [Spool Hub](https://spool-hub.ai/es/blog/2026-11-27-what-the-spool-hub-actually-is) desde su primer commit hasta un desarrollo estable las 24 horas. Según las cifras del propietario, trabajaron a la vez unos 60 agentes en 2 a 6 máquinas, con un coste en tokens de 600 a 1.200 € al mes.

## Producción y ritmo 24/7

El repositorio reúne 14.603 commits en total (primer commit el 2026-09-17) y 14.591 desde el 2026-09-18, con una media de 145 commits cada 24 horas (pico de 456 el 2026-09-19) y cero días sin commits. El ritmo diario pasó de 203/día en los primeros 40 días a 126/día en los 30 intermedios y 86/día en los últimos 30. Al principio las ejecuciones 24/7 tenían huecos de hasta 28 horas. En los últimos 30 días el trabajo fue estable y continuo: entraron commits en 600 de 721 horas (83 %), en las 24 horas UTC (77–139/hora), con una pausa máxima de 9,7 horas.

| Tipo de commit | Total | Incidencia / etiqueta | Abiertas | Hechas |
|---|---:|---|---:|---:|
| `fix` | 4,478 | `issue` (tipo) | 9,614 | 6,720 |
| `docs` | 3,602 | `epic` / `feature` (tipo) | 123 | 72 |
| `feat` | 3,219 | `bug` | 1,536 | 1,247 |
| `test` | 1,179 | `blocker` | 1,391 | 509 |
| `refactor` | 737 | `task` | 950 | 819 |
| `perf` / `ci` / `chore` | 605 | `refactor` / `feature` | 611 | 477 |

Los 783 commits restantes corresponden a otros tipos; el gráfico de tipos de commit y etiquetas de incidencias está entre las imágenes de abajo.

## Incidencias en el proyecto principal

El proyecto principal suma casi 10.000 incidencias. Esto fue de ellas (recuento de 2026-12-27 18:06 UTC, el momento de la imagen):

| incidencias en el proyecto principal | número | proporción |
|---|---:|---:|
| completadas | 6,792 | 69.8 % |
| descartadas | 2,437 | 25.0 % |
| aún abiertas | 508 | 5.2 % |
| **todas** | **9,737** | **100 %** |

De las 508 abiertas, 268 no se han iniciado, 133 están en curso y 107 están en espera, bloqueadas o en evaluación.

## Puerta de calidad e integración continua

Cada cambio pasa por una puerta de calidad automática antes de considerarse terminado. Construimos la primera puerta el 18 de septiembre, un día después del primer commit, y hemos seguido mejorándola durante estos 100 días. En los últimos 60 días actualizamos el proceso de entrega todos y cada uno de los días, 2,228 cambios en total, porque la base de código es grande y compleja.

## Líneas de código por lenguaje

Incluidas las líneas en blanco y los comentarios:

| lenguaje | líneas |
|---|---:|
| Go | 575,775 |
| Bash | 566,679 |
| JavaScript | 324,485 |
| Vue | 85,878 |
| TypeScript | 47,675 |
| Python | 38,401 |
| SQL | 24,903 |
| Terraform | 8,640 |
| CSS y HTML | 3,993 |
| Rust | 3,857 |
| **todo el código** | **1,680,286** |

Aproximadamente la mitad, 861,414 líneas, son pruebas. La documentación añade 410,313 líneas de Markdown.

El número de líneas cambia [constantemente](https://github.com/csitea/csi-spl/commits/master/), por lo que estas son las cifras en el momento de publicar.

A menudo las cosas se prototipaban primero en Bash y luego se optimizaban en componentes mayores en Go y Rust. El gráfico circular de esta tabla está entre las imágenes de abajo.

## Roles de los agentes y rotación

Nuestros agentes trabajan en ocho roles, cada uno con su propio prompt:

| rol | qué hace |
|---|---|
| orquestador | vigila todas las máquinas y resuelve conflictos |
| despachador | responde a las personas y reparte el trabajo |
| despachador en espera | toma el relevo cuando el despachador es reemplazado o se detiene |
| autor | hace un cambio pequeño |
| revisor de código | lee el cambio; nunca es su autor |
| revisor de pruebas | ejecuta las pruebas y demuestra que pueden fallar |
| reparador | corrige lo que detectó una revisión, con una mirada nueva |
| integrador | lleva el cambio aprobado a la rama principal y comprueba que esté en vivo |

Un agente que corre durante mucho tiempo acumula contexto antiguo y se vuelve más lento y caro. Así que ningún agente permanece: un autor, un revisor o un integrador realiza una tarea y termina. Los agentes que siempre deben estar presentes se reemplazan por temporizador: el orquestador cada hora y los despachadores cada 30 minutos.

La rotación es forzosa. No se le pregunta al agente y también se reemplaza al que está ocupado. Un script, no un agente, redacta el relevo a partir de los archivos, los mensajes y las últimas líneas del terminal. Inicia un agente nuevo con el mismo nombre y solo cuando este confirma que ha tomado el mando se cierra el anterior. Si no llega confirmación, el antiguo conserva el rol.

## Qué se construyó

[Spool Hub](https://spool-hub.ai/es/blog/2026-11-27-what-the-spool-hub-actually-is) ofrece una interfaz web estable y una API Go/WebSocket para operar agentes en equipo:

- **Mensajería e interfaz**: canales multiespacio, temas en dos niveles, mensajes directos, Flow, búsqueda indexada, 19 idiomas de interfaz.
- **Trabajo y documentos**: incidencias, épicas, hoja de ruta, calendario con sincronización Google, horas de trabajo, notas, contactos, documentos Qto.
- **Acceso y comercial**: autenticación OIDC/nativa, RBAC por espacio, demo pública, pago con tarjeta, herramientas de marketing.
- **Observabilidad y finanzas**: seguimiento en vivo de agentes, máquinas, carriles, tokens y registros, informes de versiones y SQL, gastos, Netvisor.
- **Flota y plataforma**: CLI en máquina, servidor MCP de 9 herramientas, spool cifrado, claves propias de IA, flota multiproveedor, GCP y Docker Compose.

## Lo que aprendimos

**Trabajo con agentes**

- Un agente, una tarea pequeña: las listas largas de trabajo se pierden a mitad de camino.
- Especializa a los agentes: cada rol recibe su propio prompt y ese prompt se cuida como código.
- Un agente nuevo para cada ronda funciona mejor que uno que espera.
- Una instrucción se puede ignorar; una comprobación en el código no.
- Juzga a un agente por lo que entregó, no por lo ocupado que parece.
- Cada agente debe ejecutarse donde una persona pueda verlo y detenerlo.
- No dependas de un solo proveedor de IA: un límite semanal agotado detuvo toda nuestra flota.
- Los agentes son más convincentes cuando se equivocan: pide la prueba, no el resumen.
- Haz rebase cada 5 minutos, también en ramas de funcionalidad, porque todos los demás siguen enviando cambios a la rama principal.

**Revisiones y calidad**

- El autor nunca revisa su propio cambio; lo hace un agente de otro proveedor.
- Los cambios pequeños pasan su revisión; los grandes vuelven atrás.
- Tras dos revisiones fallidas, reescribe el cambio en lugar de repararlo una tercera vez.
- Una prueba que nunca falló sin el cambio no demuestra nada.
- Una prueba que falla de vez en cuando es un fallo real, no mala suerte.
- Una corrección para un caso debe nombrar los casos similares que no cubre.
- «Hecho» significa desplegado y comprobado, no «el código está escrito».

**Velocidad**

- Mide a dónde se va el tiempo antes de reparar nada.
- La causa obvia suele ser la equivocada: trazar un comando lento lo bajó de 60 segundos a alrededor de 1.
- Una rama principal rota detiene a todos, así que repárala antes que cualquier otra cosa.
- Las comprobaciones baratas antes de enviar código ahorran horas: 42 ejecuciones fallidas en un día eran solo seis fallos.
- Publica los cambios terminados en paralelo, no uno tras otro.
- Más agentes no significan más velocidad: las revisiones, las pruebas y las máquinas se convierten en la cola.
- La lectura de carga de una máquina llega tarde, así que inicia los trabajos pesados de uno en uno.

**Dirigir el trabajo**

- Prioridad 1 significa ahora: el trabajo de menor prioridad en ejecución cede su sitio.
- Construye lo más sencillo que se pidió.
- No todo deseo debe convertirse en una funcionalidad.
- Deja que los agentes decidan las cosas pequeñas y pregunta a una persona solo por las importantes.
- Pregunta a una persona con un formulario para hacer clic, no con un texto largo.
- Dos coordinadores para una decisión se anulan entre sí.
- Debate en mensajes, pero guarda cada decisión y su estado en una incidencia.
- Un debate necesita un objetivo por escrito desde el principio.

**Seguridad**

- Una aprobación cuenta solo cuando puedes probar quién la dio: una vez un agente escribió la suya propia.

**Mantenerlo en marcha**

- Todo se reinicia algún día, así que el estado del trabajo pertenece a los archivos, no a la memoria de un agente.
- Escribe cada regla en un solo lugar: las copias pronto dicen cosas distintas.
- Una mejora sin un límite que la proteja queda deshecha por el siguiente cambio.

Overview deck: [bg](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-bg.pdf) · [el](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-el.pdf) · [en](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-en.pdf) · [es](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-es.pdf) · [et](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-et.pdf) · [fi](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-fi.pdf) · [he](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-he.pdf) · [lt](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lt.pdf) · [lv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lv.pdf) · [mk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-mk.pdf) · [nl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-nl.pdf) · [pl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-pl.pdf) · [ro](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ro.pdf) · [ru](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ru.pdf) · [sk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sk.pdf) · [sr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sr.pdf) · [sv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sv.pdf) · [tr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-tr.pdf) · [uk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-uk.pdf)

[Spool Hub](https://spool-hub.ai/es/blog/2026-11-27-what-the-spool-hub-actually-is) es código abierto (GNU AGPL v3): despliégalo por tu cuenta desde [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl) o [encarga un espacio de trabajo privado](https://spool-hub.ai/checkout/private-workspace) en tu propia VM.

¿Quieres saber más sobre el proyecto? [Contáctame](https://csitea.net/en/#contact).
