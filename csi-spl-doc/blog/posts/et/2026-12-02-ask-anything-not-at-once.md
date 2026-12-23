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

Eesmärk: 110 commits päevas (7-päevane keskmine).

| UTC päev | commits |
|---|---|
| 12-13 | 35 |
| 12-14 | 53 |
| 12-15 | 84 |
| 12-16 | 74 |
| 12-17 | **145** |
| 12–18 (kuni 11:16) | 39 |
| 7p / 24h | 555 (**79,3 päevas**) / 159 |

Loendatud käsuga `git rev-list --count --since=<start> --until=<end> origin/master` (ilma liitmisteta): 141/päevas (13.-27. november), 63/päevas (4.-16. detsember).

## Kes toimetab kohale

**Rajal**(üks ülesanne: ehitamine, testimine, maandumine, väljumine),**Dispetšer**(vastab/järjekorrad),**Orkestreerija**(paigutab/sulgeb),**Retsensent** (teine tarnija; pole PASS , pole maandumist).

## Aeglustumine, tardumine, tagasitulek

Paralleelmaandujad võitlesid väravakohtade pärast ja lasid maha aegunud kontrolle; serialiseerimine parandas selle ja pani seejärel kastid järjekorda. " PRIO-01 esimesena" maandus 17. detsembril; järgmisel hommikul külmusid kaks blokeeritud 1. prioriteediga eset, järjekorras oli 50/53.

18. detsembril tõstis üks tehing prioriteeti +1 võrra (5 jäi 5-le), vabastades prioriteedi 1; `do_spl_unstuck_the_queue` ( SPL-8403 ) automatiseerib selle. Alates 17. detsembrist ilmuvad kastid kordamööda vaba CPU/RAM ja 5-minutiliste ümberkirjutustega (145 commits 17. detsembril). Suured muutused (>300 rida või P1 ) jagasid ülevaate ja testid (`SPL-8408`). **Jälgimine → Read** näitab seda.

## Rekursiivne enesetäiendamine

Rekursiivne enesetäiendamine tähendab iseennast täiustava protsessi täiustamist: agendid uuendavad laevastiku koodi, juhiseid, reegleid, väravaid ja ülevaateid, et tulevased muudatused toimuksid kiiremini ja turvalisemalt.

Mõõdetud `origin/master` peal (`2026-12-23T08:33Z`, 7 päeva `12-16` – `12-23`, `git rev-list --no-merges --count`): **499/782** commits (**63,8%**) muudetud masinapargis (`csi-spl-orc/`, `.github/workflows/`, `csi-spl-iac/src/bash/run/check-pre-push*`), vs **151** (**19,3%**) tootekoodis (`csi-spl-api/`, `csi-spl-wui/`, `csi-spl-rdb/`).

Suletud ahelad:
- `db0386e3fb` jätab taasväravatamise vahele eraldiseisvate põhiliigutuste korral (6 keeldumist, igaüks ~45 min, n=1 ; pärast: pole veel mõõdetud).
- `1f30f2044a` hoiab osade vahel ühte väravapesa (37/141 oodatud jooksu, 11,3 h/24 h; pärast: pole veel mõõdetud).
- `76124c21a7` jätab brauseri e2e vahele ilma WUI muudatusteta (4/12 8-osaline käivitab 60 käivitamist, 678,2 jooksjat minutis; pärast: 4 kordusvaadatud vahemikku, plaan 1 osa).

Tootlikkus taastus 63-lt päevas (4.–16. detsember) 145-le (17. detsember) ja 111,7-le päevas (16.–23. detsember).

Limiit: omanik seab eesmärgid ja kiidab need heaks.

Spool Hub on avatud lähtekoodiga ( GNU AGPL v3 ): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl), mida haldab [Csitea Oy AB](https://csitea.net).
