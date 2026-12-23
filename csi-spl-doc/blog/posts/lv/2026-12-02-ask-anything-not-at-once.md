---
id: 2026-12-02-ask-anything-not-at-once
lang: lv
type: news
title: "No spool-hub var prasīt jebko, bet nevar dabūt visu UZREIZ ... pagaidām"
summary: "Spool-Hub darbina MI aģentus 24/7, bet ierobežoti datori un kvotas liek darbus prioritātes rindā — lietotāja pilnā kontrolē."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: a-930
agy_review: a-930
tags: [spool-hub, agents, queue, automation, open-source]
draft: true
---
## Vispirms izmēriet

Mērķis: 110 maģistrālās līnijas izmaiņas/dienā (7 dienu vidējais rādītājs).

| UTC diena | izdarīts |
|---|---|
| 12.–13. | 35.
| 12.–14. | 53.
| 12–15 | 84 |
| 12–16 | 74 |
| 12.–17. lpp. | **145** |
| 12–18 (līdz 11:16) | 39 |
| 7d / 24h | 555 (**79,3/dienā**) / 159 |

Saskaitīts, izmantojot `git rev-list --count --since=<start> --until=<end> origin/master` (bez apvienošanas): 141/dienā (13.–27. novembris), 63/dienā (4.–16. decembris).

## Kas piegādā

**Josla** (viens uzdevums: būvniecība, testēšana, nosēšanās, iziešana), **Dispečers** (atbildes/rindas), **Orkestrētājs** (novieto/noslēdz), **Recenzents** (cits piegādātājs; bez PASS, bez nosēšanās).

## Palēnināšanās, iesaldēšana, atgriešanās

Paralēlās nolaišanās moduļi cīnījās par vārtu vietām un atmeta novecojušas pārbaudes; serializācija to novērsa, pēc tam ievietojot rindā lodziņus. 17. decembrī "PRIO-01 first" bloķēja zemākas prioritātes, iesaldējot 50 no 53 rindā ievietotajiem vienumiem.

Viena transakcija palielināja atvērtās prioritātes līdz +1 (saglabājot 5 pie 5), atbrīvojot prioritāti 1; `do_spl_unstuck_the_queue` (SPL-8403) to automatizē. Tagad lodziņi tiek parādīti pēc kārtas, tiem nepieciešams brīvs CPU/RAM un tie tiek mainīti ik pēc 5 minūtēm — 17. decembrī sasniedzot 145 grozījumus. Lielas izmaiņas (>300 rindas vai P1) sadalīs koda pārskatīšanu un testēšanu ( `SPL-8408` ). **Uzraudzība → Joslas** parāda rindu.

## Rekursīva pašpilnveidošanās

Rekursīva pašpilnveidošanās nozīmē, ka sistēma uzlabo procesu, kas to uzlabo: aģenti maina flotes kodu, uzvednes, noteikumus, vārtus un pārskatīšanas plūsmu, lai vēlāk izmaiņas nolaistos ātrāk un drošāk.

Mērīts `origin/master` datnē plkst `2026-12-23T08:33Z` 7 dienu laikā ( `2026-12-16` līdz `2026-12-23` , `git rev-list --no-merges --count` ): **499 no 782** izmaiņām (**63,8%**) mainīja flotes mehānismu ( `csi-spl-orc/` , `.github/workflows/` , `csi-spl-iac/src/bash/run/check-pre-push*` ), salīdzinot ar **151** (**19,3%**) produkta kodam ( `csi-spl-api/` , `csi-spl-wui/` , `csi-spl-rdb/` ). Slēgtas cilpas: `db0386e3fb` izlaiž atkārtotu vārtēšanu, ja iejaukšanās rezultātā tiek veiktas izmaiņas, kurām nav kopīga ceļa; `1f30f2044a` satur vienu vārtu slotu pāri daļām; `76124c21a7` izlaiž pārlūkprogrammas e2e, ja WUI ievades netiek izmantotas. Izvades rādītāji atjaunoti no 63/dienā (4.–16. decembris) līdz 145/dienā 17. decembrī un 111,7/dienā laikā no 16. līdz 23. decembrim.

Robeža: sistēma neizvēlas savus mērķus; īpašnieks nosaka virzienu un apstiprina tos.

Spool Hub ir atvērtā koda programmatūra (GNU AGPL v3): [github.com/csitea/csi-spl ](https://github.com/csitea/csi-spl) , ko pārvalda [Csitea Oy AB ](https://csitea.net) .
