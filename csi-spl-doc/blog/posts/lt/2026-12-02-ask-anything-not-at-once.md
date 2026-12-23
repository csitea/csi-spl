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

Tikslas: 110 commits per dieną (7 dienų vidurkis).

| UTC diena | commits |
|---|---|
| 12-13 | 35 |
| 12-14 | 53 |
| 12-15 | 84 |
| 12-16 | 74 |
| 12-17 | **145** |
| 12–18 (iki 11:16) | 39 |
| 7d / 24h | 555 (**79,3 per dieną**) / 159 |

Skaičiuojama naudojant `git rev-list --count --since=<start> --until=<end> origin/master` (be sujungimo): 141/dieną (lapkričio 13–27 d.), 63/dieną (gruodžio 4–16 d.).

## Kas pristato

**Eismas**(viena užduotis: statyba, testavimas, nusileidimas, išėjimas),**Dispečeris**(atsakymų/eilių),**Orkestratorius**(pateikia/uždaro),**Recenzentas** (kitas tiekėjas; nėra PASS , nėra nusileidimo).

## Sulėtėjimas, sustingimas, sugrįžimas

Lygiagrečiai nusileidžiantys moduliai kovojo dėl vartų vietų ir metė pasenusius čekius; serializavimas tai ištaisė, o tada sudėjo dėžes į eilę. „ PRIO-01 first“ nusileido gruodžio 17 d.; kitą rytą du užblokuoti 1 prioriteto elementai užšalo, 50/53 laukė eilėje.

Gruodžio 18 d. viena transakcija padidino prioritetus +1 (5 liko 5), atlaisvindama 1 prioritetą; `do_spl_unstuck_the_queue` ( SPL-8403 ) tai automatizuoja. Nuo gruodžio 17 d. langeliai paeiliui gauna laisvą CPU/RAM ir 5 minučių perskaičiavimus (145 commits gruodžio 17 d.). Dideli pakeitimai (>300 eilučių arba P1 ) padalijo peržiūrą ir testus (`SPL-8408`). **Stebėjimas → Juostos** tai rodo.

## Rekursinis savęs tobulinimas

Rekursinis savęs tobulinimas reiškia paties tobulėjimo proceso tobulinimą: agentai atnaujina transporto priemonių parko kodą, raginimus, taisykles, vartus ir peržiūras, kad būsimi pakeitimai būtų įgyvendinti greičiau ir saugiau.

Matuota su `origin/master` (`2026-12-23T08:33Z`, 7 dienos `12-16` – `12-23`, `git rev-list --no-merges --count`): **499/782** commits (**63,8 %**) pakeistų įrenginių (`csi-spl-orc/`, `.github/workflows/`, `csi-spl-iac/src/bash/run/check-pre-push*`), palyginti su **151** (**19,3 %**) produkto kodu (`csi-spl-api/`, `csi-spl-wui/`, `csi-spl-rdb/`).

Uždaros kilpos:
- `db0386e3fb` praleidžia pakartotinį sinchronizavimą nesuderinamuose pagrindiniuose judesiuose (6 atsisakymai, kiekvienas po ~45 min., n=1 ; po to: dar nematuota).
- `1f30f2044a` turi vieną vartų angą per detales (37/141 laukta, 11,3 val./24 val.; po to: dar nematuota).
- `76124c21a7` praleidžia naršyklės e2e be WUI pakeitimų (4/12 8-shard paleidžiama per 60 paleidimų, 678,2 vykdymo minutės; po: 4 pakartotinių diapazonų plano 1 shard).

Produkcija atsigavo nuo 63 per dieną (gruodžio 4–16 d.) iki 145 (gruodžio 17 d.) ir 111,7 per dieną (gruodžio 16–23 d.).

Riba: savininkas nustato tikslus ir juos patvirtina.

Spool Hub yra atvirojo kodo ( GNU AGPL v3 ): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl), valdomas [Csitea Oy AB](https://csitea.net).
