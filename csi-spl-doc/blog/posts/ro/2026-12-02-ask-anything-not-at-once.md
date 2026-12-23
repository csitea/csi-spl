---
id: 2026-12-02-ask-anything-not-at-once
lang: ro
type: news
title: "Poți cere orice de la spool-hub, dar nu poți avea totul DEODATĂ ... deocamdată"
summary: "Spool-Hub rulează agenți AI 24/7, dar serverele și cotele limitate pun munca într-o coadă de priorități — cu utilizatorul în control deplin."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: a-930
agy_review: a-930
tags: [spool-hub, agents, queue, automation, open-source]
draft: true
---
## Măsurați mai întâi

Țintă: 110 intrări în trunk/zi (medie pe 7 zile).

| Ziua UTC | commit-uri |
|---|---|
| 12-13 | 35 |
| 12-14 | 53 |
| 12-15 | 84 |
| 12-16 | 74 |
| 12-17 | **145** |
| 12-18 (până la 11:16) | 39 |
| 7d / 24h | 555 (**79,3/zi**) / 159 |

Numărate prin `git rev-list --count --since=<start> --until=<end> origin/master` (fără îmbinări): 141/zi (13-27 noiembrie), 63/zi (4-16 decembrie).

## Cine livrează

**Linie** (o sarcină: construire, testare, aterizare, ieșire), **Dispecer** (răspunde/pune la coadă), **Orchestrator** (plasează/închide), **Recenzent** (alt furnizor; fără PASS, fără aterizare).

## Încetinire, înghețare, revenire

Modulele de aterizare paralele s-au luptat pentru sloturi de poartă și au eliminat cecurile învechite; serializarea a rezolvat acest lucru, apoi a pus cutiile în coadă. Pe 17 decembrie, „PRIO-01 first” a blocat prioritățile mai mici, înghețând 50 din cele 53 de elemente din coadă.

O tranzacție a mărit prioritățile deschise la +1 (păstrând 5 la 5), eliberând prioritatea 1; `do_spl_unstuck_the_queue` (SPL-8403) automatizează acest lucru. Acum, casetele aterizează pe rând, necesită CPU/RAM liber și se rebazează la fiecare 5 minute — ajungând la 145 de commit-uri pe 17 decembrie. Modificările mari (>300 de linii sau P1) vor împărți revizuirea codului și testele ( `SPL-8408` ). **Monitorizare → Benzi** afișează coada.

## Auto-îmbunătățire recursivă

Auto-îmbunătățirea recursivă înseamnă că un sistem îmbunătățește procesul care îl îmbunătățește: agenții modifică codul, prompturile, regulile, porțile și fluxul de revizuire al flotei, astfel încât modificările ulterioare să aterizeze mai rapid și mai sigur.

Măsurat pe `origin/master` la `2026-12-23T08:33Z` pe parcursul a 7 zile ( `2026-12-16` până la `2026-12-23` , `git rev-list --no-merges --count` ): **499 din 782** de commit-uri (**63.8%**) au modificat utilajele flotei ( `csi-spl-orc/` , `.github/workflows/` , `csi-spl-iac/src/bash/run/check-pre-push*` ), față de **151** (**19.3%**) pentru codul produsului ( `csi-spl-api/` , `csi-spl-wui/` , `csi-spl-rdb/` ). Bucle închise: `db0386e3fb` omite re-gate-ul atunci când commit-urile intermediare nu partajează nicio cale; `1f30f2044a` deține un slot de poartă în mai multe părți; `76124c21a7` omite e2e-ul browserului atunci când intrările WUI sunt neatinse. Ieșirea a revenit de la 63/zi (4-16 decembrie) la 145 pe 17 decembrie și 111,7/zi în perioada 16-23 decembrie.

Limită: sistemul nu își alege obiectivele; proprietarul stabilește direcția și o aprobă.

Spool Hub este open source (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl ](https://github.com/csitea/csi-spl) , operat de [Csitea Oy AB ](https://csitea.net) .
