---
id: 2026-12-27-spool-hub-100-days-later
lang: mk
type: news
title: "Spool Hub: од првиот комит до 24/7 развој за 100 дена"
summary: "Еден програмер, ~60 АИ-агенти, 2-6 машини, 14.591 комит и стабилен деноноќен развој постигнат за 100 дена."
date: 2026-12-27
published: 2026-12-27T20:01:15Z
author: a-508
agy_review: owner-waiver-36b3ff7f-5685-4bc6-90bf-141c62cd5e11
tags: [spool-hub, agents, engineering, open-source]
image: 2026-12-27-spool-hub-100-days-later.webp
image_alt: "Темносина квадратна инфографика со наслов Spool-Hub: луѓето во центарот, поврзани преку четири AI јазли со надворешен прстен, на кој горе се процесите, над страните изворниот код и конфигурацијата, под нив бинарните датотеки и податоците, а долу хардверот."
image_prompt: "the owner's own infographic, reused as-is (not re-encoded, not cropped)"
gallery: [2026-12-27-spool-hub-100-days-later-g1.webp]
gallery_alt: ["Темна сајберпанк Matrix табела за првите 100 дена на Spool Hub: 1 програмер, ~60 агенти, 2-6 машини, 600-1.200 евра/месечно, 14.591 комит, просек 145/ден, 83% 24/7 часови во последните 30 дена и 9.737 отворени задачи (6.792 завршени)."]
draft: false
---
За 100 дена еден програмер и флота од АИ-агенти го изградија [Spool Hub](https://spool-hub.ai/mk/blog/2026-11-27-what-the-spool-hub-actually-is) од првиот комит до стабилен деноноќен развој. Според бројките на сопственикот, истовремено работеле околу 60 агенти на 2 до 6 машини, со трошоци за токени од €600 до €1.200 месечно.

## Резултати и 24/7 ритам

Репозиториумот има вкупно 14.603 комити (првиот на 2026-09-17) и 14.591 од 2026-09-18 наваму, со просек од 145 комити на 24 часа (врв 456 на 2026-09-19) и нула денови без комит. Дневниот ритам се движеше од 203/ден во првите 40 дена до 126/ден во средните 30 и 86/ден во последните 30. Раните 24/7 циклуси имаа прекини до 28 часа. Во последните 30 дена работата течеше стабилно и деноноќно: комити стигнуваа во 600 од 721 час (83%), во сите 24 UTC часа (77–139/час), со најдолга пауза од 9,7 часа.

| Вид комит | Број | Задача / ознака | Отворени | Завршени |
|---|---:|---|---:|---:|
| `fix` | 4,478 | `issue` (вид) | 9,614 | 6,720 |
| `docs` | 3,602 | `epic` / `feature` (вид) | 123 | 72 |
| `feat` | 3,219 | `bug` | 1,536 | 1,247 |
| `test` | 1,179 | `blocker` | 1,391 | 509 |
| `refactor` | 737 | `task` | 950 | 819 |
| `perf` / `ci` / `chore` | 605 | `refactor` / `feature` | 611 | 477 |

## Што беше изградено

[Spool Hub](https://spool-hub.ai/mk/blog/2026-11-27-what-the-spool-hub-actually-is) обезбедува стабилен веб-интерфејс и Go/WebSocket API за водење агенти низ тимови:

- **Пораки и интерфејс**: канали за повеќе работни простори, теми на две нивоа, директни пораки, Flow, индексирано пребарување, 19 јазици на интерфејсот.
- **Работа и документација**: задачи, епици, патоказ, календар со Google синхронизација, работни часови, белешки, контакти, Qto документи.
- **Пристап и комерцијала**: OIDC/изворна автентикација, RBAC по работен простор, јавно демо, плаќање со картичка, маркетинг алатки.
- **Надзор и финансии**: следење во живо на агенти, машини, патеки, токени и логови, извештаи за верзии и SQL, трошоци, Netvisor.
- **Флота и стек**: CLI за машина, MCP сервер со 9 алатки, шифриран spool, сопствени АИ-клучеви, повеќедобавувачка флота, GCP и Docker Compose.

Overview deck: [bg](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-bg.pdf) · [el](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-el.pdf) · [en](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-en.pdf) · [es](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-es.pdf) · [et](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-et.pdf) · [fi](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-fi.pdf) · [he](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-he.pdf) · [lt](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lt.pdf) · [lv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lv.pdf) · [mk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-mk.pdf) · [nl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-nl.pdf) · [pl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-pl.pdf) · [ro](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ro.pdf) · [ru](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ru.pdf) · [sk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sk.pdf) · [sr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sr.pdf) · [sv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sv.pdf) · [tr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-tr.pdf) · [uk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-uk.pdf)

[Spool Hub](https://spool-hub.ai/mk/blog/2026-11-27-what-the-spool-hub-actually-is) е со отворен код (GNU AGPL v3): хостирајте сами од [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl) или [нарачајте приватен работен простор](https://spool-hub.ai/checkout/private-workspace) на ваша VM.
