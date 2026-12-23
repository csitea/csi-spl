---
id: 2026-12-02-ask-anything-not-at-once
lang: et
type: news
title: "Sa võid spool-hubilt kõike küsida, kuid ei saa kõike KORRAGA ... vähemalt praegu"
summary: "Spool-Hub käitab tehisaru agente ööpäevaringselt, kuid piiratud masinad ja kvoodid panevad töö prioriteedijärjekorda — kasutaja täieliku kontrolli all."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: a-930
agy_review: a-930
tags: [spool-hub, agents, queue, automation, open-source]
draft: true
---
## Mõõda kõigepealt

Eesmärk: 110 trunk commit'i päevas (7-päevane keskmine).

| UTC päev | teeb muudatusi |
|---|---|
| 12–13 | 35 |
| 12–14 | 53 |
| 12–15 | 84 |
| 12–16 | 74 |
| 12–17 | **145** |
| 12–18 (kuni 11:16) | 39 |
| 7p / 24h | 555 (**79,3 päevas**) / 159 |

Loendatud käsuga `git rev-list --count --since=<start> --until=<end> origin/master` (ilma liitmisteta): 141/päevas (13.-27. november), 63/päevas (4.-16. detsember).

## Kes toimetab kohale

**Rajal** (üks ülesanne: ehitamine, testimine, maandumine, väljumine), **Dispetšer** (vastab/järjekorrad), **Orkestreerija** (paigutab/sulgeb), **Retsensent** (teine tarnija; kui pole LÄBI, siis pole ka maandumist).

## Aeglustumine, tardumine, tagasitulek

Paralleelmaandurid võitlesid väravapesade pärast ja tühistasid aegunud kontrolle; serialiseerimine parandas selle ja pani seejärel kastid järjekorda. 17. detsembril blokeeris "PRIO-01 first" madalama prioriteediga üksused, külmutades 50 järjekorras olnud üksusest.

Üks tehing tõstis avatud prioriteedid +1 võrra (hoides 5 5-l), vabastades prioriteedi 1; `do_spl_unstuck_the_queue` (SPL-8403) automatiseerib selle. Kastid maanduvad nüüd kordamööda, vajavad vaba protsessori/mälu ja muudavad järjekorda iga 5 minuti järel – 17. detsembril saavutati 145 commit. Suured muudatused (>300 rida või P1) jagavad koodi ülevaatuse ja testid ( `SPL-8408` ). **Jälgimine → Read** näitab järjekorda.

## Rekursiivne enesetäiendamine

Rekursiivne enesetäiendamine tähendab, et süsteem täiustab seda täiustavat protsessi: agendid muudavad laevastiku koodi, juhiseid, reegleid, väravaid ja ülevaatusvoogu, et hilisemad muudatused maanduksid kiiremini ja turvalisemalt.

Mõõdetud `origin/master` peal kell `2026-12-23T08:33Z` 7 päeva jooksul ( `2026-12-16` kuni `2026-12-23` , `git rev-list --no-merges --count` ): **499 782-st** commit'ist (**63,8%**) muutis masinaparki ( `csi-spl-orc/` , `.github/workflows/` , `csi-spl-iac/src/bash/run/check-pre-push*` ), vs **151** (**19,3%**) tootekoodi ( `csi-spl-api/` , `csi-spl-wui/` , `csi-spl-rdb/` ) puhul. Suletud tsüklid: `db0386e3fb` jätab taasaktiveerimise vahele, kui sekkuvad commit'id ei jaga teed; `1f30f2044a` omab ühte väravapesa osade vahel; `76124c21a7` jätab brauseri e2e vahele, kui WUI sisendeid ei puudutata. Väljund taastus 63-lt päevas (4.–16. detsember) 145-ni 17. detsembril ja 111,7-ni päevas ajavahemikus 16.–23. detsember.

Piirang: süsteem ei vali oma eesmärke; omanik määrab suuna ja kiidab need heaks.

Spool Hub on avatud lähtekoodiga (GNU AGPL v3): [github.com/csitea/csi-spl ](https://github.com/csitea/csi-spl) , mida haldab [Csitea Oy AB ](https://csitea.net) .
