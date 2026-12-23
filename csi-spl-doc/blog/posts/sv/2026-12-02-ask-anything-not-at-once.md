---
id: 2026-12-02-ask-anything-not-at-once
lang: sv
type: news
title: "Du kan be spool-hub om vad som helst, men du kan inte få allt PÅ EN GÅNG ... än så länge"
summary: "Spool-Hub kör AI-agenter dygnet runt, men ändliga maskiner och kvoter lägger jobbet i en prioritetskö — med användaren i full kontroll."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: a-930
agy_review: a-930
tags: [spool-hub, agents, queue, automation, open-source]
draft: true
---
## Mät först

Mål: 110 commits /dag (7-dagarssnitt).

| UTC dag | commits |
|---|---|
| 12-13 | 35 |
| 12-14 | 53 |
| 12-15 | 84 |
| 12-16 | 74 |
| 12-17 | **145** |
| 12-18 (till 11:16) | 39 |
| 7d / 24h | 555 (**79,3/dag**) / 159 |

Räknat via `git rev-list --count --since=<start> --until=<end> origin/master` (inga sammanslagningar): 141/dag (13-27 nov), 63/dag (4-16 dec).

## Vem levererar

**Körfält**(en uppgift: bygga, testa, markera, avsluta),**Dispatcher**(svar/köer),**Orkestrator**(platser/stänger),**Granskare** (annan leverantör; inget PASS , ingen mark).

## Avmattning, frysning, comeback

Parallella landare kämpade om grindplatser och släppte inaktuella kontroller; serialisering fixade det och köade sedan lådor. " PRIO-01 först" landade 17 december; nästa morgon frös två blockerade prioritets-1-föremål 50/53 i kö.

Den 18 december höjdes prioriteten för en transaktion till +1 (5 förblev 5), vilket frigjorde prioritet 1; `do_spl_unstuck_the_queue` ( SPL-8403 ) automatiserar det. Sedan den 17 december landar boxar i tur och ordning med ledig CPU/RAM och 5-minuters rebaser (145 commits den 17 december). Stora förändringar (>300 rader eller P1 ) delade granskningar och tester (`SPL-8408`). **Övervakning → Banor** visar det.

## Rekursiv självförbättring

Rekursiv självförbättring innebär att förbättra processen som förbättrar sig själv: agenter uppdaterar flottkod, prompter, regler, grindar och granskningar så att framtida förändringar sker snabbare och säkrare.

Mätt på `origin/master` (`2026-12-23T08:33Z`, 7 dagar `12-16` – `12-23`, `git rev-list --no-merges --count`): **499/782** commits (**63.8%**) ändrade maskinparksmaskiner (`csi-spl-orc/`, `.github/workflows/`, `csi-spl-iac/src/bash/run/check-pre-push*`), jämfört med **151** (**19.3%**) produktkod (`csi-spl-api/`, `csi-spl-wui/`, `csi-spl-rdb/`).

Slutna slingor:
- `db0386e3fb` hoppar över omstart vid osammanhängande masterdrag (6 vägran, ~45 min vardera, n=1 ; efter: ej mätt än).
- `1f30f2044a` har en grindplats över olika delar (37/141 väntade körningar, 11,3 h/24 h; efter: ej mätt än).
- `76124c21a7` hoppar över webbläsarens e2e utan WUI ändringar (4/12 8-shard körs på 60 pushes, 678.2 runner-min; efter: 4 omspelade intervall planerar 1 shard).

Produktionen återhämtade sig från 63/dag (4-16 december) till 145 (17 december) och 111,7/dag (16-23 december).

Gräns: ägaren sätter mål och godkänner.

Spool Hub är öppen källkod ( GNU AGPL v3 ): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl), drivs av [Csitea Oy AB](https://csitea.net).
