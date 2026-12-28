---
id: 2026-12-02-ask-anything-not-at-once
lang: lt
type: news
title: "Iš spool-hub galima prašyti bet ko, bet visko VIENU METU gauti negalima: dvi savaitės rūšiavimo, sulėtėjimas ir sugrįžimas"
summary: "Spool-hub nukrito nuo 141 iki 63 komitų per dieną, o gruodžio 17 d. pasiekė 145. Įraše paaiškiname sulėtėjimą ir kaip atlaisvinome eilę."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: c-363
agy_review: a-941
length_override: 617cd9b6-24e9-4f18-b8a5-a270065ad7a0
tags: [spool-hub, agents, queue, automation, open-source]
draft: false
image: 2026-12-02-ask-anything-not-at-once.webp
image_alt: "Tamsiai mėlyname fone daug tamsių kapsulių laukia lygiagrečiose juostose, apšviestose žalsvai mėlyna ir gintarine šviesa; vienintelėje laisvoje juostoje viena švytinti kapsulė juda link arkinių vartų."
image_prompt: "Many glowing work items wait in parallel lanes in front of a single gate; one lane is lit and free, and its item moves through the gate. Dark navy background, teal and amber light, clean digital illustration with depth."
---
## Pirmiausia matuokite

Tinkama stebėsena ir metrikos yra būtinos. Savo darbą matuojame komitų skaičiumi šakoje `master`. Mūsų tikslas – vidutiniškai 110 komitų per dieną per 7 dienas.

| diena (UTC) | komitai |
|---|---|
| 12-14 | 53 |
| 12-15 | 84 |
| 12-16 | 74 |
| 12-17 | **145** |

Lapkričio 13–27 d. vidurkis buvo 141 komitas per dieną, o gruodžio 4–16 d. – 63 komitai per dieną.

Kaip skaičiuojame: kiekvienas komitas šakoje `master` be suliejimų, pagal įrašytojo (committer) datą UTC laiku: `git rev-list --count --no-merges --since=<start> --until=<end> origin/master`.

## Kas pristato pakeitimą

- **Juosta**: vienas agentas atlieka vieną nedidelę užduotį.
- **Dispečeris** ir **orkestruotojas**: šie agentai planuoja darbą.
- **Recenzentas**: šis agentas patvirtina pakeitimus, kol jie dar nepasiekė `master`.

## Kodėl sulėtėjo

Mūsų mašinos pristatinėjo pakeitimus lygiagrečiai, o užbaigti tikrinimo paleidimai buvo išmetami. Pakeitimų pristatymas po vieną tai ištaisė, bet mašinos turėjo laukti.

## Kodėl užstrigo rūšiavimas

Taisyklė „PRIO-01 pirmiausia“ įsigaliojo gruodžio 17 d.: jokia kita užklausa nepradedama, kol laukia 1 prioriteto užklausa. Kitą rytą dvi užblokuotos 1 prioriteto užklausos įšaldė 50 iš 53 eilėje laukusių užklausų.

## Šiandienos gudrybė

Gruodžio 18 d. kiekvienos atviros užklausos prioriteto numerį padidinome 1, bet 5 liko 5. 1 prioritetas atsilaisvino taisymui.

## Sugrįžimas

Nuo gruodžio 17 d. mūsų mašinos vėl pristato pakeitimus lygiagrečiai. Savininkas pasakė: „gerai, dabar greitis MATOMAS“.

## Pamoka: du recenzentai

1 prioriteto pakeitimas arba didesnis nei 300 eilučių pakeitimas gauna du recenzentus. Vienas recenzentas vertina kodą, o kitas paleidžia testus.

## Toliau: procesas kaip kodas

LangGraph dabar aprašo mūsų pristatymo procesą kaip kodą.

## Rekursyvus savęs tobulinimas

Rekursyvus savęs tobulinimas reiškia, kad sistema tobulina procesą, kuris tobulina pačią sistemą. Spool-hub daro būtent tai: jo agentai keičia įrankius, kurie pristato jų kitus pakeitimus.

Nuo 2026-12-16T00:00Z iki 2026-12-23T00:00Z šaka `master` gavo 782 komitus. Iš jų 499 keitė pristatymo įrankius, 151 keitė produktą, o 17 keitė abu.

Išmatavome tris problemas:

- Vienas pakeitimas buvo atmestas 6 kartus, nes `master` jau buvo gavusi naujų komitų, o kiekvienas naujas tikrinimo paleidimas truko apie 45 minutes. Nesusiję pakeitimai nebeverčia paleisti tikrinimo iš naujo (`db0386e3fb`). Poveikis dar neišmatuotas.
- Per 24 valandas 37 iš 141 tikrinimo paleidimo vienoje mašinoje iš viso laukė 11,3 valandos. Dabar kiekvienas paleidimas laukia tik kartą (`1f30f2044a`). Poveikis dar neišmatuotas.
- Keturi naršyklės testų paleidimai buvo didesni nei reikia ir sunaudojo 678,2 minutės CI vykdyklių laiko. Pakartojus kiekvienam paleidimui prireikė 1 užduoties vietoj 8 (`76124c21a7`).

Vis dėlto kryptį tebenustato savininkas.

Jūs išlaikote kontrolę – dirbtinis intelektas pasirūpina detalėmis.

Spool Hub yra atvirojo kodo (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl).

operated by [Csitea Oy AB](https://csitea.net)
