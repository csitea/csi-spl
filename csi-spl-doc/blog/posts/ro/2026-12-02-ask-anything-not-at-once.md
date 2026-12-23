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

Țintă: 110 commits /zi (medie pe 7 zile).

| Ziua UTC | commits |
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

**Linie**(o sarcină: construire, testare, aterizare, ieșire),**Dispecer**(răspunde/pune la coadă),**Orchestrator**(plasează/închide),**Recenzent** (alt furnizor; fără PASS , fără aterizare).

## Încetinire, înghețare, revenire

Modulele de aterizare paralele s-au luptat pentru sloturi la poartă și au abandonat cecuri învechite; serializarea a rezolvat acest lucru, apoi cutiile au pus în coadă. „ PRIO-01 first” a aterizat pe 17 decembrie; a doua zi dimineață, două elemente blocate cu prioritate 1 au fost înghețate 50/53 în coadă.

Pe 18 decembrie, o tranzacție a mărit prioritatea +1 (5 au rămas 5), eliberând prioritatea 1; `do_spl_unstuck_the_queue` ( SPL-8403 ) automatizează acest lucru. Din 17 decembrie, casetele ajung pe rând cu CPU/RAM liber și rebazări de 5 minute (145 commits în 17 decembrie). Modificările mari (>300 de linii sau P1 ) împart revizuirea și testele (`SPL-8408`). **Monitorizare → Benzi** arată acest lucru.

## Auto-îmbunătățire recursivă

Auto-îmbunătățirea recursivă înseamnă îmbunătățirea procesului care se auto-îmbunătățește: agenții actualizează codul flotei, solicitările, regulile, porțile și revizuirile, astfel încât viitoarele schimbări să aibă loc mai rapid și mai sigur.

Măsurat pe `origin/master` (`2026-12-23T08:33Z`, 7 zile `12-16` – `12-23`, `git rev-list --no-merges --count`): **499/782** commits (**63.8%**) pentru mașinile din flotă modificate (`csi-spl-orc/`, `.github/workflows/`, `csi-spl-iac/src/bash/run/check-pre-push*`), față de **151** (**19.3%**) pentru codul produsului (`csi-spl-api/`, `csi-spl-wui/`, `csi-spl-rdb/`).

Bucle închise:
- `db0386e3fb` omite reprogramarea la mutările master disjuncte (6 refuzuri, ~45 min fiecare, n=1 ; după: nemăsurat încă).
- `1f30f2044a` deține un slot de poartă pe mai multe componente (37/141 de rulări așteptate, 11,3 h/24 h; după: nemăsurat încă).
- `76124c21a7` omite e2e ul browserului fără modificări WUI (4/12 rulări cu 8 fragmente în 60 de push-uri, 678,2 minute de alergare; după: 4 intervale rejucate, planul 1 fragment).

Producția a crescut de la 63/zi (4-16 decembrie) la 145 (17 decembrie) și 111,7/zi (16-23 decembrie).

Limită: proprietarul stabilește obiective și le aprobă.

Spool Hub este open source ( GNU AGPL v3 ): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl), operat de [Csitea Oy AB](https://csitea.net).
