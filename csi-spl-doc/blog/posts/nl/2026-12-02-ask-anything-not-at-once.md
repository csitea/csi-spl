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

| UTC-dag | commits |
|---|---|
| 12-13 | 35 |
| 12-14 | 53 |
| 12-15 | 84 |
| 12-16 | 74 |
| 12-17 | **145** |
| 12-18 (tot 11:16) | 39 |
| 7d / 24u | 555 (**79,3/dag**) / 159 |

Geteld via `git rev-list --count --since=<start> --until=<end> origin/master` (geen merges): 141/dag (13-27 nov), 63/dag (4-16 dec).

Wie levert?

**Lane** (één taak: bouwen, testen, landen, afsluiten), **Dispatcher** (beantwoordt vragen/wachtrijen), **Orchestrator** (plaatst/sluit), **Reviewer** (andere leverancier; geen PASS, geen landing).

## Vertragen, bevriezen, terugkomen

Parallelle landers vochten om gate-slots en verwierpen verouderde controles; serialisatie loste dat op, waarna dozen in de wachtrij werden geplaatst. Op 17 december blokkeerde "PRIO-01 first" lagere prioriteiten, waardoor 50 van de 53 items in de wachtrij vastliepen.

Eén transactie verhoogde de openstaande prioriteiten met +1 (prioriteit 5 bleef 5), waardoor prioriteit 1 vrijkwam; `do_spl_unstuck_the_queue` (SPL- `SPL-8408` ). **Monitoring → Lanes** toont de wachtrij.

## Recursieve zelfverbetering

Recursieve zelfverbetering betekent dat een systeem het proces verbetert dat het systeem verbetert: agenten wijzigen de code, prompts, regels, poorten en beoordelingsstroom van de vloot, zodat latere wijzigingen sneller en veiliger worden doorgevoerd.

Gemeten op `origin/master` op `2026-12-23T08:33Z` over 7 dagen ( `2026-12-16` tot `2026-12-23` , `git rev-list --no-merges --count` ): **499 van de 782** commits (**63,8%**) hebben de fleet machinery gewijzigd ( `csi-spl-orc/` , `.github/workflows/` , `csi-spl-iac/src/bash/run/check-pre-push*` ), versus **151** (**19,3%**) voor productcode ( `csi-spl-api/` , `csi-spl-wui/` , `csi-spl-rdb/` ). Gesloten lussen: `db0386e3fb` slaat re-gating over wanneer tussenliggende commits geen pad delen; `1f30f2044a` houdt één poortsleuf vast over meerdere onderdelen; `76124c21a7` slaat browser e2e over wanneer WUI-ingangen niet worden aangeraakt. De output herstelde van 63/dag (4-16 december) naar 145 op 17 december en 111,7/dag tussen 16 en 23 december.

Beperking: het systeem kiest zijn doelen niet zelf; de eigenaar bepaalt de richting en keurt deze goed.

Spool Hub is open source (GNU AGPL v3): [github.com/csitea/csi-spl ](https://github.com/csitea/csi-spl) , beheerd door [Csitea Oy AB ](https://csitea.net) .
