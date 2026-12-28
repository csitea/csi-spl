---
id: 2026-12-02-ask-anything-not-at-once
lang: sv
type: news
title: "Du kan be spool-hub om vad som helst, men du kan inte få allt PÅ EN GÅNG: två veckor av triage, en inbromsning och en comeback"
summary: "spool-hub föll från 141 till 63 commits per dag och nådde 145 den 17 december. Inlägget förklarar inbromsningen och hur vi frigjorde kön."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: c-363
agy_review: a-941
length_override: 617cd9b6-24e9-4f18-b8a5-a270065ad7a0
tags: [spool-hub, agents, queue, automation, open-source]
draft: false
image: 2026-12-02-ask-anything-not-at-once.webp
image_alt: "Mot en mörk marinblå bakgrund väntar många mörka kapslar i parallella filer kantade av turkost och bärnstensfärgat ljus; i den enda lediga filen rör sig en ensam lysande kapsel mot en välvd port."
image_prompt: "Many glowing work items wait in parallel lanes in front of a single gate; one lane is lit and free, and its item moves through the gate. Dark navy background, teal and amber light, clean digital illustration with depth."
---
## Mät först

Ordentlig övervakning och bra mätvärden är ett måste. Vi mäter vårt arbete i antalet commits på `master`. Vårt mål är i genomsnitt 110 commits per dag över 7 dagar.

| dag (UTC) | commits |
|---|---|
| 12-14 | 53 |
| 12-15 | 84 |
| 12-16 | 74 |
| 12-17 | **145** |

Genomsnittet var 141 commits per dag från 13 till 27 november och 63 commits per dag från 4 till 16 december.

Så räknar vi: varje commit på `master` utom merge-commits, efter committer-datum i UTC: `git rev-list --count --no-merges --since=<start> --until=<end> origin/master`.

## Vem levererar en ändring

- **Lane**: en agent utför en liten uppgift.
- **Dispatcher** och **orkestrerare**: dessa agenter planerar arbetet.
- **Granskare**: den här agenten godkänner ändringar innan de når `master`.

## Varför det gick långsammare

Våra maskiner levererade ändringar parallellt, och färdiga verifieringskörningar kastades bort. Att leverera en ändring i taget löste det, men då fick maskinerna vänta.

## Varför triagen fastnade

Regeln ”PRIO-01 först” kom den 17 december: ingen annan begäran startar medan en begäran med prioritet 1 väntar. Nästa morgon frös två blockerade begäranden med prioritet 1 fast 50 av 53 köade begäranden.

## Dagens knep

Den 18 december höjde vi prioritetsnumret för varje öppen begäran med 1, men 5 förblev 5. Prioritet 1 var då ledig för reparationen.

## Comebacken

Sedan den 17 december levererar våra maskiner åter ändringar sida vid sida. Ägaren sa: ”bra, nu är hastigheten SYNLIG”.

## Lärdom: två granskare

En ändring med prioritet 1, eller en ändring på mer än 300 rader, får två granskare. Den ena granskaren bedömer koden och den andra kör testerna.

## Nästa steg: flödet som kod

LangGraph beskriver nu vår leveransprocess som kod.

## Rekursiv självförbättring

Rekursiv självförbättring innebär att ett system förbättrar den process som förbättrar systemet. spool-hub gör just detta: dess agenter ändrar de verktyg som levererar deras nästa ändringar.

Från 2026-12-16T00:00Z till 2026-12-23T00:00Z fick `master` 782 commits. Av dessa ändrade 499 leveransverktygen, 151 produkten och 17 båda.

Vi mätte tre problem:

- En ändring avvisades 6 gånger eftersom `master` hade fått nya commits under tiden, och varje ny verifieringskörning tog cirka 45 minuter. Orelaterade ändringar tvingar inte längre fram en ny körning (`db0386e3fb`). Effekten är ännu inte mätt.
- Under 24 timmar väntade 37 av 141 verifieringskörningar på en maskin sammanlagt 11,3 timmar. Varje körning väntar nu bara en gång (`1f30f2044a`). Effekten är ännu inte mätt.
- Fyra webbläsartestkörningar var större än nödvändigt och använde 678,2 minuter runner-tid. I en omkörning behövde varje körning 1 jobb i stället för 8 (`76124c21a7`).

Ägaren bestämmer dock fortfarande riktningen.

Du behåller kontrollen – AI:n sköter detaljerna.

Spool Hub är öppen källkod (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl).

operated by [Csitea Oy AB](https://csitea.net)
