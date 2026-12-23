---
id: 2026-12-02-ask-anything-not-at-once
lang: sk
type: news
title: "Od spool-hubu môžete chcieť čokoľvek, ale nemôžete mať všetko NARAZ ... zatiaľ"
summary: "Spool-Hub spúšťa AI agentov 24/7, no obmedzené stroje a kvóty radia prácu do prioritného frontu — pod plnou kontrolou používateľa."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: a-930
agy_review: a-930
tags: [spool-hub, agents, queue, automation, open-source]
draft: true
---
## Najprv zmerajte

Cieľ: 110 commits /deň (7-dňový priemer).

| deň UTC | commits |
|---|---|
| 12-13 | 35 |
| 12-14 | 53 |
| 12-15 | 84 |
| 12-16 | 74 |
| 12-17 | **145** |
| 12 – 18 (do 11:16) | 39 |
| 7 dní / 24 hodín | 555 (**79,3/deň**) / 159 |

Počítané pomocou `git rev-list --count --since=<start> --until=<end> origin/master` (bez zlúčení): 141/deň (13. – 27. novembra), 63/deň (4. – 16. decembra).

## Kto dodáva

**Dráha**(jedna úloha: zostaviť, otestovať, pristátie, výjazd),**Dispečer**(odpovede/rady),**Orchestrátor**(umiestňuje/uzatvára),**Recenzent** (iný dodávateľ; ak PASS , žiadne pristátie).

## Spomalenie, zamrznutie, návrat

Paralelné pristávacie moduly bojovali o sloty brán a zhadzovali staré šeky; serializácia to opravila a potom zaradila schránky do frontu. „ PRIO-01 first“ pristál 17. decembra; nasledujúce ráno dve blokované položky s prioritou 1 zamrzli v pomere 50/53.

18. decembra jedna transakcia zvýšila priority o +1 (5 zostalo 5), čím uvoľnila prioritu 1; `do_spl_unstuck_the_queue` ( SPL-8403 ) to automatizuje. Od 17. decembra sa boxy postupne dostávajú s voľným CPU/RAM a 5-minútovými rebasemi (145 commits 17. decembra). Veľké zmeny (>300 riadkov alebo P1 ) rozdelili kontrolu a testy (`SPL-8408`). **Monitorovanie → Dráhy** to ukazuje.

## Rekurzívne sebazdokonaľovanie

Rekurzívne sebazdokonaľovanie znamená zlepšovanie procesu, ktorý sa zlepšuje sám: agenti aktualizujú kód vozového parku, výzvy, pravidlá, brány a kontroly, aby budúce zmeny prebiehali rýchlejšie a bezpečnejšie.

Merané na `origin/master` (`2026-12-23T08:33Z`, 7 dní `12-16` – `12-23`, `git rev-list --no-merges --count`): **499/782** commits (**63,8 %**) zmenilo strojový park (`csi-spl-orc/`, `.github/workflows/`, `csi-spl-iac/src/bash/run/check-pre-push*`), oproti **151** (**19,3 %**) kódu produktu (`csi-spl-api/`, `csi-spl-wui/`, `csi-spl-rdb/`).

Uzavreté slučky:
- `db0386e3fb` preskakuje opätovné hradlovanie pri disjunktných hlavných ťahoch (6 odmietnutí, každé ~45 min, n=1 ; po: ešte nemerané).
- `1f30f2044a` drží jeden slot brány naprieč súčiastkami (37/141 čakaní na behy, 11,3 h/24 h; po: ešte nemerané).
- `76124c21a7` preskočí e2e prehliadača bez zmien WUI (4/12 8-shardov beží v 60 pushoch, 678,2 runner-min; po: 4 opakovaných rozsahoch plán 1 shard).

Produkcia sa zotavila zo 63/deň (4. – 16. decembra) na 145 (17. decembra) a 111,7/deň (16. – 23. decembra).

Limit: vlastník si stanovuje ciele a schvaľuje ich.

Spool Hub je open source ( GNU AGPL v3 ): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl), prevádzkovaný spoločnosťou [Csitea Oy AB](https://csitea.net).
