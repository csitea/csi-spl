---
id: 2026-12-02-ask-anything-not-at-once
lang: lv
type: news
title: "No spool-hub var lūgt jebko, bet visu VIENLAICĪGI dabūt nevar: divas nedēļas šķirošanas, palēnināšanās un atgriešanās"
summary: "Spool-hub kritās no 141 līdz 63 komitiem dienā un 17. decembrī sasniedza 145. Rakstā skaidrojam palēnināšanos un to, kā atbrīvojām rindu."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: c-363
agy_review: a-941
length_override: 617cd9b6-24e9-4f18-b8a5-a270065ad7a0
tags: [spool-hub, agents, queue, automation, open-source]
draft: false
image: 2026-12-02-ask-anything-not-at-once.webp
image_alt: "Tumši zilā fonā daudzas tumšas kapsulas gaida paralēlās joslās, ko apmalo zilganzaļa un dzintara gaisma; vienīgajā brīvajā joslā viena mirdzoša kapsula virzās uz arkveida vārtiem."
image_prompt: "Many glowing work items wait in parallel lanes in front of a single gate; one lane is lit and free, and its item moves through the gate. Dark navy background, teal and amber light, clean digital illustration with depth."
---
## Vispirms mēri

Pienācīga uzraudzība un metrikas ir obligātas. Savu darbu mērām pēc komitu skaita zarā `master`. Mūsu mērķis ir vidēji 110 komiti dienā 7 dienu periodā.

| diena (UTC) | komiti |
|---|---|
| 12-14 | 53 |
| 12-15 | 84 |
| 12-16 | 74 |
| 12-17 | **145** |

Vidējais rādītājs bija 141 komits dienā no 13. līdz 27. novembrim un 63 komiti dienā no 4. līdz 16. decembrim.

Kā skaitām: katrs komits zarā `master` bez sapludināšanas komitiem, pēc komitētāja datuma UTC laikā: `git rev-list --count --no-merges --since=<start> --until=<end> origin/master`.

## Kas piegādā izmaiņas

- **Josla**: viens aģents veic vienu nelielu uzdevumu.
- **Dispečers** un **orķestrētājs**: šie aģenti plāno darbu.
- **Recenzents**: šis aģents apstiprina izmaiņas, pirms tās nonāk `master`.

## Kāpēc darbs palēninājās

Mūsu mašīnas piegādāja izmaiņas paralēli, un pabeigtās pārbaudes palaišanas tika izmestas. Izmaiņu piegāde pa vienai to novērsa, taču mašīnām nācās gaidīt.

## Kāpēc šķirošana iestrēga

Noteikums „PRIO-01 vispirms” stājās spēkā 17. decembrī: neviens cits pieprasījums nesākas, kamēr gaida pieprasījums ar prioritāti 1. Nākamajā rītā divi bloķēti pieprasījumi ar prioritāti 1 iesaldēja 50 no 53 rindā gaidošajiem pieprasījumiem.

## Šodienas triks

18. decembrī katra atvērtā pieprasījuma prioritātes numuram pieskaitījām 1, bet 5 palika 5. Prioritāte 1 atbrīvojās labojumam.

## Atgriešanās

Kopš 17. decembra mūsu mašīnas atkal piegādā izmaiņas paralēli. Īpašnieks teica: „labi, tagad ātrums ir REDZAMS”.

## Mācība: divi recenzenti

Izmaiņa ar prioritāti 1 vai izmaiņa, kas pārsniedz 300 rindiņas, saņem divus recenzentus. Viens recenzents vērtē kodu, bet otrs palaiž testus.

## Tālāk: process kā kods

LangGraph tagad apraksta mūsu piegādes procesu kā kodu.

## Rekursīva sevis pilnveidošana

Rekursīva sevis pilnveidošana nozīmē, ka sistēma uzlabo procesu, kas uzlabo pašu sistēmu. Spool-hub dara tieši to: tā aģenti maina rīkus, kas piegādā viņu nākamās izmaiņas.

No 2026-12-16T00:00Z līdz 2026-12-23T00:00Z zars `master` saņēma 782 komitus. No tiem 499 mainīja piegādes rīkus, 151 mainīja produktu, bet 17 mainīja abus.

Mēs izmērījām trīs problēmas:

- Viena izmaiņa tika noraidīta 6 reizes, jo zarā `master` bija parādījušies jauni komiti, un katra jaunā pārbaudes palaišana ilga apmēram 45 minūtes. Nesaistītas izmaiņas vairs neliek palaist pārbaudi no jauna (`db0386e3fb`). Ietekme vēl nav izmērīta.
- 24 stundu laikā 37 no 141 pārbaudes palaišanas vienā mašīnā kopā gaidīja 11,3 stundas. Tagad katra palaišana gaida tikai vienreiz (`1f30f2044a`). Ietekme vēl nav izmērīta.
- Četras pārlūka testu palaišanas bija lielākas nekā nepieciešams un patērēja 678,2 minūtes CI izpildītāju laika. Atkārtojumā katrai palaišanai vajadzēja 1 darbu 8 vietā (`76124c21a7`).

Tomēr virzienu joprojām nosaka īpašnieks.

Jūs saglabājat kontroli – mākslīgais intelekts parūpējas par detaļām.

Spool Hub ir atvērtā pirmkoda (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl).

operated by [Csitea Oy AB](https://csitea.net)
