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

Cieľ: 110 commitov kmeňa/deň (7-dňový priemer).

| deň UTC | potvrdenia |
|---|---|
| 12 – 13 | 35 |
| 12 – 14 | 53 |
| 12 – 15 | 84 |
| 12 – 16 | 74 |
| 12 – 17 | **145** |
| 12 – 18 (do 11:16) | 39 |
| 7 dní / 24 hodín | 555 (**79,3/deň**) / 159 |

Počítané pomocou `git rev-list --count --since=<start> --until=<end> origin/master` (bez zlúčení): 141/deň (13. – 27. novembra), 63/deň (4. – 16. decembra).

## Kto dodáva

**Dráha** (jedna úloha: zostaviť, otestovať, pristátie, výjazd), **Dispečer** (odpovede/rady), **Orchestrátor** (umiestňuje/uzatvára), **Recenzent** (iný dodávateľ; ak NEUSPEŠÍ, nie je možné pristáť).

## Spomalenie, zamrznutie, návrat

Paralelné moduly bojovali o sloty brán a zahodili staré šeky; serializácia to opravila a potom zaradila schránky do frontu. 17. decembra funkcia „PRIO-01 first“ zablokovala nižšie priority a zmrazila 50 z 53 položiek v fronte.

Jedna transakcia zvýšila otvorené priority o +1 (5 zostala na 5), čím uvoľnila prioritu 1; `do_spl_unstuck_the_queue` (SPL-8403) to automatizuje. Boxy teraz pristávajú postupne, vyžadujú voľné CPU/RAM a rebase každých 5 minút – 17. decembra dosiahne 145 commitov. Veľké zmeny (> 300 riadkov alebo P1) rozdelia kontrolu kódu a testy ( `SPL-8408` ). **Monitorovanie → Dráhy** zobrazuje front.

## Rekurzívne sebazdokonaľovanie

Rekurzívne sebazdokonaľovanie znamená, že systém vylepšuje proces, ktorý ho vylepšuje: agenti menia kód flotily, výzvy, pravidlá, brány a postup kontroly, takže neskoršie zmeny sa prejavia rýchlejšie a bezpečnejšie.

Merané na `origin/master` o `2026-12-23T08:33Z` počas 7 dní ( `2026-12-16` až `2026-12-23` , `git rev-list --no-merges --count` ): **499 zo 782** commitov (**63,8 %**) zmenilo strojový park ( `csi-spl-orc/` , `.github/workflows/` , `csi-spl-iac/src/bash/run/check-pre-push*` ), oproti **151** (**19,3 %**) pre kód produktu ( `csi-spl-api/` , `csi-spl-wui/` , `csi-spl-rdb/` ). Uzavreté slučky: `db0386e3fb` preskočí opätovné načítanie, keď medziľahlé commity nezdieľajú žiadnu cestu; `1f30f2044a` drží jeden slot hradla naprieč súčiastkami; `76124c21a7` preskočí e2e prehliadača, keď sú vstupy WUI nedotknuté. Výstup sa obnovil zo 63/deň (4. – 16. decembra) na 145 17. decembra a na 111,7/deň v období od 16. do 23. decembra.

Limit: systém si nevyberá svoje ciele; vlastník určuje smer a schvaľuje ich.

Spool Hub je open source (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl ](https://github.com/csitea/csi-spl) , prevádzkovaný spoločnosťou [Csitea Oy AB ](https://csitea.net) .
