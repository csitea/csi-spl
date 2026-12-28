---
id: 2026-12-02-ask-anything-not-at-once
lang: sk
type: news
title: "Od spool-hubu môžete chcieť čokoľvek, ale nemôžete mať všetko NARAZ: dva týždne triáže, spomalenie a návrat"
summary: "Spool-hub klesol zo 141 na 63 commitov denne a 17. decembra dosiahol 145. Tento článok vysvetľuje spomalenie a ako sme uvoľnili frontu."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: c-363
agy_review: a-941
length_override: 617cd9b6-24e9-4f18-b8a5-a270065ad7a0
tags: [spool-hub, agents, queue, automation, open-source]
draft: false
image: 2026-12-02-ask-anything-not-at-once.webp
image_alt: "Na tmavomodrom pozadí čaká veľa tmavých kapsúl v paralelných dráhach lemovaných tyrkysovým a jantárovým svetlom; v jedinej voľnej dráhe sa jedna žiariaca kapsula pohybuje k oblúkovej bráne."
image_prompt: "Many glowing work items wait in parallel lanes in front of a single gate; one lane is lit and free, and its item moves through the gate. Dark navy background, teal and amber light, clean digital illustration with depth."
---
## Najprv merať

Poriadny monitoring a metriky sú nevyhnutnosť. Našu prácu meriame počtom commitov na `master`. Naším cieľom je priemerne 110 commitov denne za 7 dní.

| deň (UTC) | commity |
|---|---|
| 12-14 | 53 |
| 12-15 | 84 |
| 12-16 | 74 |
| 12-17 | **145** |

Priemer bol 141 commitov denne od 13. do 27. novembra a 63 commitov denne od 4. do 16. decembra.

Ako počítame: každý commit na `master` bez merge commitov, podľa dátumu committera v UTC: `git rev-list --count --no-merges --since=<start> --until=<end> origin/master`.

## Kto dodáva zmenu

- **Lane**: jeden agent robí jednu malú úlohu.
- **Dispatcher** a **orchestrator**: títo agenti plánujú prácu.
- **Reviewer**: tento agent schvaľuje zmeny skôr, ako sa dostanú na `master`.

## Prečo sme spomalili

Naše stroje dodávali zmeny paralelne a dokončené overovacie behy sa zahadzovali. Dodávanie jednej zmeny naraz to vyriešilo, ale stroje čakali.

## Prečo sa triáž zasekla

Pravidlo „najprv PRIO-01“ prišlo 17. decembra: žiadna iná požiadavka sa nespustí, kým čaká požiadavka s prioritou 1. Na druhý deň ráno dve zablokované požiadavky s prioritou 1 zmrazili 50 z 53 požiadaviek vo fronte.

## Dnešný trik

18. decembra sme každej otvorenej požiadavke zvýšili číslo priority o 1, ale 5 zostala 5. Priorita 1 bola voľná na opravu.

## Návrat

Od 17. decembra naše stroje opäť dodávajú zmeny paralelne. Vlastník povedal: „dobre, teraz je rýchlosť VIDITEĽNÁ“.

## Ponaučenie: dvaja revieweri

Zmena s prioritou 1 alebo zmena s viac ako 300 riadkami dostane dvoch reviewerov. Jeden reviewer posudzuje kód a druhý spúšťa testy.

## Ďalej: tok ako kód

LangGraph teraz opisuje náš proces dodávania ako kód.

## Rekurzívne sebazlepšovanie

Rekurzívne sebazlepšovanie znamená, že systém zlepšuje proces, ktorý zlepšuje tento systém. Spool-hub to robí: jeho agenti menia nástroje, ktoré dodávajú ich ďalšie zmeny.

Od 2026-12-16T00:00Z do 2026-12-23T00:00Z dostal `master` 782 commitov. Z nich 499 zmenilo nástroje na dodávanie, 151 zmenilo produkt a 17 zmenilo oboje.

Namerali sme tri problémy:

- Jedna zmena bola 6-krát odmietnutá, pretože na `master` pribudli novšie commity, a každý nový overovací beh trval asi 45 minút. Nesúvisiace zmeny už nevynucujú nový beh (`db0386e3fb`). Účinok zatiaľ nie je zmeraný.
- Za 24 hodín 37 zo 141 overovacích behov na jednom stroji čakalo spolu 11,3 hodiny. Každý beh teraz čaká iba raz (`1f30f2044a`). Účinok zatiaľ nie je zmeraný.
- Štyri behy testov v prehliadači boli väčšie, než bolo treba, a spotrebovali 678,2 minúty času runnerov. Pri opakovanom prehraní potreboval každý beh 1 úlohu namiesto 8 (`76124c21a7`).

Napriek tomu smer stále určuje vlastník.

Vy máte kontrolu - AI sa stará o detaily.

Spool Hub je open source (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl).

operated by [Csitea Oy AB](https://csitea.net)
