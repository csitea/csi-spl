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

Mål: 110 trunk-commits/dag (7-dagarssnitt).

| UTC-dag | åtaganden |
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

**Körfält** (en uppgift: bygga, testa, markera, avsluta), **Dispatcher** (svar/köer), **Orkestrator** (platser/stänger), **Granskare** (annan leverantör; inget GODKÄNT, ingen mark).

## Avmattning, frysning, comeback

Parallella landare kämpade om grindplatser och kasserade inaktuella kontroller; serialisering fixade det och köade sedan lådor. Den 17 december blockerade "PRIO-01 först" lägre prioriteter och fryste 50 av 53 objekt i kö.

En transaktion höjde öppna prioriteter till +1 (5 behölls vid 5), vilket frigjorde prioritet 1; `do_spl_unstuck_the_queue` (SPL-8403) automatiserar detta. Boxar landar nu i tur och ordning, kräver ledig CPU/RAM och rebaserar var 5:e minut — och når 145 commits den 17 december. Stora förändringar (>300 rader eller P1) kommer att dela upp kodgranskning och tester ( `SPL-8408` ). **Övervakning → Banor** visar kön.

## Rekursiv självförbättring

Rekursiv självförbättring innebär att ett system förbättrar processen som förbättrar det: agenter ändrar flottans kod, uppmaningar, regler, grindar och granskningsflöde så att senare ändringar sker snabbare och säkrare.

Mätt på `origin/master` kl. `2026-12-23T08:33Z` över 7 dagar ( `2026-12-16` till `2026-12-23` , `git rev-list --no-merges --count` ): **499 av 782** commits (**63,8%**) ändrade maskinparkens maskineri ( `csi-spl-orc/` , `.github/workflows/` , `csi-spl-iac/src/bash/run/check-pre-push*` ), jämfört med **151** (**19,3%**) för produktkod ( `csi-spl-api/` , `csi-spl-wui/` , `csi-spl-rdb/` ). Slutna loopar: `db0386e3fb` hoppar över omregistrering när mellanliggande commits inte delar någon sökväg; `1f30f2044a` har en grindplats över olika delar; `76124c21a7` hoppar över webbläsarens e2e när WUI-indata inte påverkas. Utdata återhämtade sig från 63/dag (4-16 december) till 145 den 17 december och 111,7/dag under 16-23 december.

Gräns: systemet väljer inte sina mål; ägaren sätter riktningen och godkänner.

Spool Hub är öppen källkod (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl ](https://github.com/csitea/csi-spl) , drivs av [Csitea Oy AB ](https://csitea.net) .
