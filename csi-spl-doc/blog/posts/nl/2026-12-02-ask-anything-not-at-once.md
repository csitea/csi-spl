---
id: 2026-12-02-ask-anything-not-at-once
lang: nl
type: news
title: "Je kunt de spool-hub alles vragen, maar je kunt niet alles TEGELIJK krijgen: twee weken triage, een vertraging en een comeback"
summary: "De spool-hub zakte van 141 naar 63 commits per dag en haalde 145 op 17 december. Deze post legt de vertraging uit en hoe we de wachtrij vrijmaakten."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: c-363
agy_review: a-941
length_override: 617cd9b6-24e9-4f18-b8a5-a270065ad7a0
tags: [spool-hub, agents, queue, automation, open-source]
draft: false
image: 2026-12-02-ask-anything-not-at-once.webp
image_alt: "Op een donker marineblauwe achtergrond wachten veel donkere capsules in parallelle banen met turquoise en amberkleurig licht; in de enige vrije baan beweegt één gloeiende capsule naar een gewelfde poort."
image_prompt: "Many glowing work items wait in parallel lanes in front of a single gate; one lane is lit and free, and its item moves through the gate. Dark navy background, teal and amber light, clean digital illustration with depth."
---
## Eerst meten

Goede monitoring en goede metrieken zijn een must. We meten ons werk aan het aantal commits op `master`. Ons doel is gemiddeld 110 commits per dag over 7 dagen.

| dag (UTC) | commits |
|---|---|
| 12-14 | 53 |
| 12-15 | 84 |
| 12-16 | 74 |
| 12-17 | **145** |

Het gemiddelde was 141 commits per dag van 13 tot 27 november, en 63 commits per dag van 4 tot 16 december.

Zo tellen we: elke commit op `master` zonder merges, op committerdatum in UTC: `git rev-list --count --no-merges --since=<start> --until=<end> origin/master`.

## Wie levert een wijziging op

- **Lane**: één agent doet één kleine taak.
- **Dispatcher** en **orchestrator**: deze agents plannen het werk.
- **Reviewer**: deze agent keurt wijzigingen goed voordat ze `master` bereiken.

## Waarom het trager ging

Onze machines leverden wijzigingen parallel op, en afgeronde verificatieruns werden weggegooid. Eén wijziging tegelijk opleveren loste dat op, maar de machines stonden te wachten.

## Waarom de triage vastliep

De regel „PRIO-01 eerst“ kwam op 17 december: geen enkel ander verzoek start zolang er een verzoek met prioriteit 1 wacht. De volgende ochtend hielden twee geblokkeerde verzoeken met prioriteit 1 in totaal 50 van de 53 wachtende verzoeken tegen.

## De truc van vandaag

Op 18 december verhoogden we het prioriteitsnummer van elk open verzoek met 1, maar 5 bleef 5. Prioriteit 1 was vrij voor de reparatie.

## De comeback

Sinds 17 december leveren onze machines weer wijzigingen naast elkaar op. De eigenaar zei: „goed, nu is de snelheid ZICHTBAAR“.

## Les: twee reviewers

Een wijziging met prioriteit 1, of een wijziging van meer dan 300 regels, krijgt twee reviewers. De ene reviewer beoordeelt de code, de andere draait de tests.

## Volgende stap: de flow als code

LangGraph beschrijft ons opleveringsproces nu als code.

## Recursieve zelfverbetering

Recursieve zelfverbetering betekent dat een systeem het proces verbetert dat het systeem verbetert. De spool-hub doet dat: zijn agents wijzigen de tools die hun volgende wijzigingen opleveren.

Van 2026-12-16T00:00Z tot 2026-12-23T00:00Z ontving `master` 782 commits. Daarvan wijzigden 499 de opleveringstools, 151 het product en 17 allebei.

We hebben drie problemen gemeten:

- Eén wijziging werd 6 keer geweigerd omdat `master` intussen nieuwere commits had, en elke nieuwe verificatierun duurde ongeveer 45 minuten. Wijzigingen die er niets mee te maken hebben, dwingen niet langer een nieuwe run af (`db0386e3fb`). Het effect is nog niet gemeten.
- In 24 uur wachtten 37 van de 141 verificatieruns op één machine in totaal 11,3 uur. Elke run wacht nu nog maar één keer (`1f30f2044a`). Het effect is nog niet gemeten.
- Vier browsertestruns waren groter dan nodig en gebruikten 678,2 minuten runnertijd. In een herhaling had elke run 1 job nodig in plaats van 8 (`76124c21a7`).

Toch bepaalt de eigenaar nog steeds de richting.

Jij houdt de controle - de AI regelt de details.

Spool Hub is open source (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl).

operated by [Csitea Oy AB](https://csitea.net)
