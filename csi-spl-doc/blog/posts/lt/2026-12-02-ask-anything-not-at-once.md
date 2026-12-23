---
id: 2026-12-02-ask-anything-not-at-once
lang: lt
type: news
title: "Iš spool-hub galite paprašyti bet ko, bet negalite gauti visko IŠ KARTO ... kol kas"
summary: "Spool-Hub vykdo DI agentus 24/7, bet ribotos mašinos ir kvotos rikiuoja darbus prioritetų eilėje — visiškai kontroliuojant naudotojui."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: a-930
agy_review: a-930
tags: [spool-hub, agents, queue, automation, open-source]
draft: true
---
## Pirmiausia išmatuokite

Tikslas: 110 magistralinių pakeitimų/dieną (7 dienų vidurkis).

| UTC diena | įvykdo |
|---|---|
| 12–13 | 35 |
| 12–14 | 53 |
| 12–15 | 84 |
| 12–16 | 74 |
| 12–17 | **145** |
| 12–18 (iki 11:16) | 39 |
| 7d / 24h | 555 (**79,3 per dieną**) / 159 |

Skaičiuojama naudojant `git rev-list --count --since=<start> --until=<end> origin/master` (be sujungimo): 141/dieną (lapkričio 13–27 d.), 63/dieną (gruodžio 4–16 d.).

## Kas pristato

**Eismas** (viena užduotis: statyba, testavimas, nusileidimas, išėjimas), **Dispečeris** (atsakymų/eilių), **Orkestratorius** (pateikia/uždaro), **Recenzentas** (kitas tiekėjas; jei nėra PASS, nėra nusileidimo).

## Sulėtėjimas, sustingimas, sugrįžimas

Lygiagrečiai nusileidžiantys moduliai kovojo dėl vartų vietų ir atmetė pasenusius patikrinimus; serializavimas tai ištaisė, o tada sudėjo langelius į eilę. Gruodžio 17 d. „PRIO-01 first“ blokavo žemesnio prioriteto elementus, užšaldydamas 50 iš 53 eilėje laukusių elementų.

Viena transakcija padidino atvirų prioritetų skaičių +1 (5 išliko ties 5), atlaisvindama 1 prioritetą; `do_spl_unstuck_the_queue` (SPL-8403) tai automatizuoja. Dabar langeliai nusileidžia paeiliui, reikalauja laisvos CPU/RAM vietos ir keičia bazę kas 5 minutes – gruodžio 17 d. pasiekti 145 pakeitimai. Dideli pakeitimai (>300 eilučių arba P1) padalins kodo peržiūrą ir testavimą ( `SPL-8408` ). **Stebėjimas → Eilės** rodo eilę.

## Rekursinis savęs tobulinimas

Rekursinis savęs tobulinimas reiškia, kad sistema tobulina procesą, kuris ją tobulina: agentai keičia transporto priemonių parko kodą, raginimus, taisykles, vartus ir peržiūros srautą, kad vėlesni pakeitimai vyktų greičiau ir saugiau.

Išmatuota `origin/master` serveryje `2026-12-23T08:33Z` per 7 dienas ( `2026-12-16` iki `2026-12-23` , `git rev-list --no-merges --count` ): **499 iš 782** pakeitimų (**63,8 %**) pakeitė įrenginių parką ( `csi-spl-orc/` , `.github/workflows/` , `csi-spl-iac/src/bash/run/check-pre-push*` ), palyginti su **151** (**19,3 %**) produkto kodui ( `csi-spl-api/` , `csi-spl-wui/` , `csi-spl-rdb/` ). Uždari ciklai: `db0386e3fb` praleidžia pakartotinį sinchronizavimą, kai įsikišantys pakeitimai nebendrina kelio; `1f30f2044a` turi vieną vartų lizdą tarp dalių; `76124c21a7` praleidžia naršyklės e2e, kai WUI įvesties duomenys neliečiami. Išvestis atsigavo nuo 63 per dieną (gruodžio 4–16 d.) iki 145 gruodžio 17 d. ir 111,7 per dieną gruodžio 16–23 d.

Riba: sistema nepasirenka savo tikslų; savininkas nustato kryptį ir juos patvirtina.

„Spool Hub“ yra atvirojo kodo programa (GNU AGPL v3): [github.com/csitea/csi-spl ](https://github.com/csitea/csi-spl) , valdoma [Csitea Oy AB ](https://csitea.net) .
