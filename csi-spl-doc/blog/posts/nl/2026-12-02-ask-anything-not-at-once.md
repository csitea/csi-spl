---
id: 2026-12-02-ask-anything-not-at-once
lang: nl
type: news
title: "Je kunt spool-hub alles vragen, maar je krijgt niet alles TEGELIJK ... voorlopig"
summary: "Spool-Hub draait AI-agenten 24/7, maar beperkte machines en quota zetten werk in een prioriteitswachtrij — met de gebruiker volledig aan het stuur."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: a-930
agy_review: a-930
tags: [spool-hub, agents, queue, automation, open-source]
draft: true
---
## Eerst meten

Doel: 110 commits per dag (gemiddelde over 7 dagen).

| UTC dag | commits |
|---|---|
| 12-13 | 35 |
| 12-14 | 53 |
| 12-15 | 84 |
| 12-16 | 74 |
| 12-17 | **145** |
| 12-18 (tot 11:16) | 39 |
| 7d / 24u | 555 (**79,3/dag**) / 159 |

Geteld via `git rev-list --count --since=<start> --until=<end> origin/master` (geen merges): 141/dag (13-27 nov), 63/dag (4-16 dec).

## Wie levert?

**Lane**(één taak: bouwen, testen, landen, afsluiten),**Dispatcher**(beantwoordt vragen/wachtrijen),**Orchestrator**(plaatst/sluit),**Reviewer** (andere leverancier; geen PASS , geen landing).

## Vertragen, bevriezen, terugkomen

Parallelle landingsplaatsen streden om gate-slots en lieten verouderde controles vallen; serialisatie loste dat op, waarna de dozen in de wachtrij werden geplaatst. " PRIO-01 eerst" landde op 17 december; de volgende ochtend zorgden twee geblokkeerde prioriteit-1 items ervoor dat 50/53 in de wachtrij vastliepen.

Op 18 december verhoogde één transactie de prioriteit met +1 (5 bleven op 5), waardoor prioriteit 1 vrijkwam; `do_spl_unstuck_the_queue` ( SPL-8403 ) automatiseert dit. Sinds 17 december komen de systemen beurtelings binnen met vrije CPU/RAM en rebase-tijden van 5 minuten (145 commits op 17 december). Grote wijzigingen (>300 regels of P1 ) worden verdeeld over review en tests (`SPL-8408`). **Monitoring → Lanes** toont dit.

## Recursieve zelfverbetering

Recursieve zelfverbetering betekent het verbeteren van het proces dat zichzelf verbetert: agenten actualiseren de vlootcode, prompts, regels, poorten en beoordelingen, zodat toekomstige wijzigingen sneller en veiliger worden doorgevoerd.

Gemeten op `origin/master` (`2026-12-23T08:33Z`, 7 dagen `12-16` – `12-23`, `git rev-list --no-merges --count`): **499/782** commits (**63,8%**) hebben de fleet machinery gewijzigd (`csi-spl-orc/`, `.github/workflows/`, `csi-spl-iac/src/bash/run/check-pre-push*`), versus **151** (**19,3%**) productcode (`csi-spl-api/`, `csi-spl-wui/`, `csi-spl-rdb/`).

Gesloten lussen:
- `db0386e3fb` slaat het opnieuw instellen van de poort over bij afzonderlijke hoofdzetten (6 weigeringen, ~45 min elk, n=1 ; daarna: nog niet gemeten).
- `1f30f2044a` houdt één gate-sleuf vast over meerdere onderdelen (37/141 runs gewacht, 11,3 uur/24 uur; daarna: nog niet gemeten).
- `76124c21a7` slaat browser e2e over zonder WUI wijzigingen (4/12 8-shard runs in 60 pushes, 678.2 runner-min; daarna: 4 herhaalde ranges plannen 1 shard).

De productie herstelde zich van 63 per dag (4-16 december) naar 145 (17 december) en 111,7 per dag (16-23 december).

Beperking: de eigenaar stelt doelen vast en keurt deze goed.

Spool Hub is open source ( GNU AGPL v3 ): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl), beheerd door [Csitea Oy AB](https://csitea.net).
