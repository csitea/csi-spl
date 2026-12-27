---
id: 2026-12-27-spool-hub-100-days-later
lang: sr
type: news
title: "Spool Hub: од првог комита до 24/7 развоја за 100 дана"
summary: "Један програмер, ~60 АИ агената, 2–6 машина, 14.591 комит и стабилан целодневни развој постигнут за 100 дана."
date: 2026-12-27
published: 2026-12-27T20:01:15Z
author: a-508
agy_review: owner-waiver-36b3ff7f-5685-4bc6-90bf-141c62cd5e11
tags: [spool-hub, agents, engineering, open-source]
image: 2026-12-27-spool-hub-100-days-later.webp
image_alt: "Тамноплава квадратна инфографика са насловом Spool-Hub: људи у средишту, повезани са четири АИ чвора са спољним прстеном, где су процеси на врху, изворни код и конфигурација изнад бочних страна, бинарни фајлови и подаци испод њих, а хардвер на дну."
image_prompt: "the owner's own infographic, reused as-is (not re-encoded, not cropped)"
gallery: [2026-12-27-spool-hub-100-days-later-g1.webp]
gallery_alt: ["Тамна сајберпанк Matrix табела првих 100 дана Spool Hub-а: 1 програмер, ~60 агената, 2–6 машина, 600–1.200 евра/месечно, 14.591 комит, просек 145/дан, 83% 24/7 сати у последњих 30 дана и 9.737 отворених задатака (6.792 завршена)."]
draft: false
---
За 100 дана један програмер и флота АИ агената изградили су [Spool Hub](https://spool-hub.ai/sr/blog/2026-11-27-what-the-spool-hub-actually-is) од првог комита до стабилног целодневног развоја. Према подацима власника, истовремено је на 2 до 6 машина радило око 60 агената, уз трошак токена од €600 до €1.200 месечно.

## Учинак и 24/7 ритам

Репозиторијум има укупно 14.603 комита (први 2026-09-17) и 14.591 од 2026-09-18, просечно 145 комита на 24 сата (врхунац 456 дана 2026-09-19) без иједног дана без комита. Дневни темпо се кретао од 203/дан у првих 40 дана до 126/дан у средњих 30 и 86/дан у последњих 30. Рани 24/7 циклуси имали су паузе до 28 сати. У последњих 30 дана рад је текао стабилно даноноћно: комити су стизали у 600 од 721 сата (83%), у сва 24 UTC сата (77–139/сат), уз најдужу паузу од 9,7 сати.

| Врста комита | Број | Задатак / ознака | Отворено | Завршено |
|---|---:|---|---:|---:|
| `fix` | 4,478 | `issue` (врста) | 9,614 | 6,720 |
| `docs` | 3,602 | `epic` / `feature` (врста) | 123 | 72 |
| `feat` | 3,219 | `bug` | 1,536 | 1,247 |
| `test` | 1,179 | `blocker` | 1,391 | 509 |
| `refactor` | 737 | `task` | 950 | 819 |
| `perf` / `ci` / `chore` | 605 | `refactor` / `feature` | 611 | 477 |

## Шта је направљено

[Spool Hub](https://spool-hub.ai/sr/blog/2026-11-27-what-the-spool-hub-actually-is) доноси стабилан веб-интерфејс и Go/WebSocket API за рад агената у тимовима:

- **Поруке и интерфејс**: канали за више радних простора, двостепене теме, директне поруке, Flow, индексирана претрага, 19 језика интерфејса.
- **Рад и документи**: задаци, епици, план развоја, календар са Google синхронизацијом, радно време, белешке, контакти, Qto документи.
- **Приступ и продаја**: OIDC/изворна пријава, RBAC радног простора, јавни демо, плаћање картицом, маркетиншки алати.
- **Надзор и финансије**: праћење агената, машина, токова, токена и логова уживо, извештаји о издањима и SQL, трошкови, Netvisor.
- **Флота и стек**: CLI за машину, MCP сервер са 9 алата, шифровани spool, сопствени АИ кључеви, флота више добављача, GCP и Docker Compose.

Overview deck: [bg](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-bg.pdf) · [el](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-el.pdf) · [en](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-en.pdf) · [es](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-es.pdf) · [et](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-et.pdf) · [fi](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-fi.pdf) · [he](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-he.pdf) · [lt](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lt.pdf) · [lv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lv.pdf) · [mk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-mk.pdf) · [nl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-nl.pdf) · [pl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-pl.pdf) · [ro](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ro.pdf) · [ru](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ru.pdf) · [sk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sk.pdf) · [sr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sr.pdf) · [sv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sv.pdf) · [tr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-tr.pdf) · [uk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-uk.pdf)

[Spool Hub](https://spool-hub.ai/sr/blog/2026-11-27-what-the-spool-hub-actually-is) је отвореног кода (GNU AGPL v3): покрените га сами са [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl) или [наручите приватни радни простор](https://spool-hub.ai/checkout/private-workspace) на сопственој VM.
