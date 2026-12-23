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

Mērķis: 110 commits dienā (7 dienu vidējais rādītājs).

| UTC diena | commits |
|---|---|
| 12-13 | 35 |
| 12-14 | 53 |
| 12-15 | 84 |
| 12-16 | 74 |
| 12-17 | **145** |
| 12–18 (līdz 11:16) | 39 |
| 7d / 24h | 555 (**79,3/dienā**) / 159 |

Saskaitīts, izmantojot `git rev-list --count --since=<start> --until=<end> origin/master` (bez apvienošanas): 141/dienā (13.–27. novembris), 63/dienā (4.–16. decembris).

## Kas piegādā

**Josla**(viens uzdevums: būvniecība, testēšana, nosēšanās, iziešana),**Dispečers**(atbildes/rindas),**Orkestrētājs**(novieto/noslēdz),**Recenzents** (cits piegādātājs; nav PASS , nav nosēšanās).

## Palēnināšanās, iesaldēšana, atgriešanās

Paralēlās nolaišanās moduļi cīnījās par vārtu vietām un nometa novecojušas pārbaudes; serializācija to novērsa, pēc tam ievietoja rindā kastes. " PRIO-01 first" nolaidās 17. decembrī; nākamajā rītā divi bloķēti 1. prioritātes vienumi iesaldēja 50/53 rindā.

18. decembrī viena transakcija palielināja prioritātes par +1 (5 palika 5), atbrīvojot 1. prioritāti; `do_spl_unstuck_the_queue` ( SPL-8403 ) to automatizē. Kopš 17. decembra kastes pēc kārtas nonāk ar brīvu CPU/RAM un 5 minūšu atkārtotām bāzēm (145 commits 17. decembrī). Lielas izmaiņas (>300 rindas vai P1 ) sadalīja pārskatu un testus (`SPL-8408`). **Uzraudzība → joslas** to parāda.

## Rekursīva pašpilnveidošanās

Rekursīva pašpilnveidošanās nozīmē pašapkalpošanās procesa uzlabošanu: aģenti atjaunina autoparka kodu, uzvednes, noteikumus, vārtus un pārskatus, lai turpmākās izmaiņas stātos spēkā ātrāk un drošāk.

Mērīts `origin/master` (`2026-12-23T08:33Z`, 7 dienas `12-16` – `12-23`, `git rev-list --no-merges --count`): **499/782** commits (**63,8%**) mainītajā flotes tehnoloģijā (`csi-spl-orc/`, `.github/workflows/`, `csi-spl-iac/src/bash/run/check-pre-push*`), salīdzinot ar **151** (**19,3%**) produkta kodu (`csi-spl-api/`, `csi-spl-wui/`, `csi-spl-rdb/`).

Slēgtas cilpas:
- `db0386e3fb` izlaiž atkārtotu vārtēšanu nesavienotos meistara gājienos (6 atteikumi, ~45 min katrs, n=1 ; pēc: vēl nav mērīts).
- `1f30f2044a` satur vienu vārtu slotu pāri detaļām (37/141 gaidītie braucieni, 11,3 h/24 h; pēc tam: vēl nav mērīts).
- `76124c21a7` izlaiž pārlūkprogrammas e2e bez WUI izmaiņām (4/12 8-shard tiek palaisti 60 nospiešanās rezultātos, 678,2 runner-min; pēc: 4 atkārtoti atskaņotiem diapazoniem, 1. plāna shard).

Ražošana atjaunojās no 63/dienā (4.–16. decembris) līdz 145 (17. decembris) un 111,7/dienā (16.–23. decembris).

Ierobežojums: īpašnieks nosaka mērķus un tos apstiprina.

Spool Hub ir atvērtā koda programmatūra ( GNU AGPL v3 ): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl), ko pārvalda [Csitea Oy AB](https://csitea.net).
