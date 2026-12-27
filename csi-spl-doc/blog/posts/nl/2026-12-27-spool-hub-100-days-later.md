---
id: 2026-12-27-spool-hub-100-days-later
lang: nl
type: news
title: "Spool Hub: van de eerste commit naar 24/7 ontwikkeling in 100 dagen"
summary: "Eén ontwikkelaar, ~60 AI-agents, 2–6 machines, 14.591 commits en stabiele 24/7 ontwikkeling bereikt in 100 dagen."
date: 2026-12-27
published: 2026-12-27T23:50:08Z
author: a-508
agy_review: a-609
length_override: a82465d2-3182-4d12-a335-36c4acb9b5bd
tags: [spool-hub, agents, engineering, open-source]
image: 2026-12-27-spool-hub-100-days-later.webp
image_alt: "Een donkerblauwe vierkante infographic met de titel Spool-Hub: mensen in het midden, via vier AI-knooppunten verbonden met een buitenring met processen bovenaan, broncode en configuratie boven de zijkanten, binaries en data daaronder en hardware onderaan."
image_prompt: "the owner's own infographic, reused as-is (not re-encoded, not cropped)"
gallery: [2026-12-27-spool-hub-100-days-later-g1.webp, 2026-12-27-spool-hub-100-days-later-g2.webp, 2026-12-27-spool-hub-100-days-later-g3.webp]
gallery_alt: ["Donkere cyberpunk Matrix-tabel van de eerste 100 dagen van Spool Hub: 1 ontwikkelaar, ~60 agents, 2–6 machines, 600–1.200 EUR/maand, 14.591 commits, 145/dag gemiddeld, 83% 24/7-uren in de laatste 30 dagen en 9.737 geopende issues (6.792 afgerond).", "Donker Matrix-cirkeldiagram van 1,680,286 regels code in 10 talen: Go 34.3 %, Bash 33.7 %, JavaScript 19.3 % en Vue 5.1 %, naast TypeScript, Python, SQL, Terraform, CSS + HTML en Rust.", "Donker Matrix-diagram met een cirkeldiagram van 14,603 commits per soort (fix 30.7 %, docs 24.7 %, feat 22.0 %, test 8.1 %, other 5.4 %, refactor 5.0 %, perf / ci / chore 4.1 %) en gekoppelde balken opened/done voor issues met de labels bug, blocker, task en refactor / feature."]
draft: false
---
In 100 dagen bouwden één ontwikkelaar en een vloot AI-agents [Spool Hub](https://spool-hub.ai/nl/blog/2026-11-27-what-the-spool-hub-actually-is) van de eerste commit tot stabiele 24/7 ontwikkeling. Volgens de cijfers van de eigenaar draaiden zo'n 60 agents tegelijk op 2 tot 6 machines, met tokenkosten van €600 tot €1.200 per maand.

## Output en 24/7-ritme

De repository bevat 14.603 commits in totaal (eerste commit op 2026-09-17) en 14.591 sinds 2026-09-18, gemiddeld 145 commits per 24 uur (piek 456 op 2026-09-19) zonder één dag zonder commit. Het dagtempo liep van 203/dag in de eerste 40 dagen naar 126/dag in de middelste 30 en 86/dag in de laatste 30 dagen. Vroege 24/7-runs hadden gaten tot 28 uur. In de laatste 30 dagen liep het werk stabiel en dag en nacht door: commits landden in 600 van de 721 uur (83%), in alle 24 UTC-uren (77–139/uur), met een langste pauze van 9,7 uur.

| Commit-soort | Aantal | Issue / label | Geopend | Afgerond |
|---|---:|---|---:|---:|
| `fix` | 4,478 | `issue` (soort) | 9,614 | 6,720 |
| `docs` | 3,602 | `epic` / `feature` (soort) | 123 | 72 |
| `feat` | 3,219 | `bug` | 1,536 | 1,247 |
| `test` | 1,179 | `blocker` | 1,391 | 509 |
| `refactor` | 737 | `task` | 950 | 819 |
| `perf` / `ci` / `chore` | 605 | `refactor` / `feature` | 611 | 477 |

De overige 783 commits vallen onder andere soorten; het diagram van commitsoorten en issuelabels staat tussen de afbeeldingen hieronder.

## Issues in het hoofdproject

Het hoofdproject telt bijna 10.000 issues. Dit is ermee gebeurd (telling van 2026-12-27 18:06 UTC, het moment van de afbeelding):

| issues in het hoofdproject | aantal | aandeel |
|---|---:|---:|
| afgerond | 6,792 | 69.8 % |
| afgewezen | 2,437 | 25.0 % |
| nog open | 508 | 5.2 % |
| **totaal** | **9,737** | **100 %** |

Van de 508 open issues zijn er 268 niet gestart, 133 in uitvoering en 107 in de wacht, geblokkeerd of in beoordeling.

## Kwaliteitspoort en continue integratie

Elke wijziging passeert een automatische kwaliteitspoort voordat zij als klaar telt. We bouwden de eerste poort op 18 september, één dag na de eerste commit, en hebben haar de 100 dagen sindsdien blijven verbeteren. In de afgelopen 60 dagen werkten we het leveringsproces elke dag bij — 2,228 wijzigingen in totaal — omdat de codebase groot en complex is.

## Regels code per taal

Inclusief lege regels en commentaar:

| taal | regels |
|---|---:|
| Go | 575,775 |
| Bash | 566,679 |
| JavaScript | 324,485 |
| Vue | 85,878 |
| TypeScript | 47,675 |
| Python | 38,401 |
| SQL | 24,903 |
| Terraform | 8,640 |
| CSS en HTML | 3,993 |
| Rust | 3,857 |
| **alle code** | **1,680,286** |

Ongeveer de helft daarvan, 861,414 regels, bestaat uit tests. De documentatie voegt nog eens 410,313 regels Markdown toe.

Het aantal regels verandert [voortdurend](https://github.com/csitea/csi-spl/commits/master/), dus dit zijn de cijfers op het moment van publicatie.

Dingen werden vaak eerst in Bash geprototyped en daarna geoptimaliseerd tot grotere componenten in Go en Rust. Het cirkeldiagram bij deze tabel staat tussen de afbeeldingen hieronder.

## Agentrollen en rotatie

Onze agenten werken in acht rollen, elk met een eigen prompt:

| rol | wat die doet |
|---|---|
| orchestrator | bewaakt alle machines en beslecht conflicten |
| dispatcher | beantwoordt mensen en verdeelt het werk |
| stand-by dispatcher | neemt het over wanneer de dispatcher wordt vervangen of stopt |
| auteur | maakt één kleine wijziging |
| codereviewer | leest de wijziging; het is nooit de auteur ervan |
| testreviewer | draait de tests en bewijst dat ze kunnen falen |
| reparateur | herstelt wat een review vond, met een frisse blik |
| lander | brengt de goedgekeurde wijziging naar de hoofdtak en controleert of zij live is |

Een agent die lang draait raakt vol met oude context en wordt trager en duurder. Daarom blijft geen enkele agent hangen: een auteur, reviewer of lander doet één taak en stopt. De agenten die er altijd moeten zijn worden op een timer vervangen: de orchestrator elk uur, de dispatchers elke 30 minuten.

De rotatie is afgedwongen. De agent wordt niets gevraagd, en ook een bezige agent wordt vervangen. Een script, geen agent, schrijft de overdracht uit de bestanden, de berichten en de laatste regels van de terminal. Het start een verse agent onder dezelfde naam, en pas wanneer die bevestigt de rol te hebben overgenomen wordt de oude gesloten. Komt er geen bevestiging, dan behoudt de oude agent de rol.

## Wat er is gebouwd

[Spool Hub](https://spool-hub.ai/nl/blog/2026-11-27-what-the-spool-hub-actually-is) biedt een stabiele webinterface en een Go/WebSocket-API om agents over teams te draaien:

- **Berichten & UI**: kanalen over werkruimtes heen, onderwerpen op twee niveaus, DM's, Flow, geïndexeerd zoeken, 19 UI-talen.
- **Werk & documenten**: issues, epics, roadmap, agenda met Google-sync, werkuren, notities, contacten, Qto-documenten.
- **Toegang & commercieel**: OIDC/eigen authenticatie, werkruimte-RBAC, publieke demo, kaartbetaling, marketingtools.
- **Observability & financiën**: live monitoring van agents, machines, lanes, tokens en logs, release- & SQL-rapporten, uitgaven, Netvisor.
- **Vloot & stack**: machine-CLI, 9-tool MCP-server, versleutelde spool, eigen AI-sleutels, multi-vendorvloot, GCP & Docker Compose.

## Wat we hebben geleerd

**Werken met agenten**

- Eén agent, één kleine taak: lange werklijsten raken halverwege zoek.
- Specialiseer de agenten: elke rol krijgt een eigen prompt, en die prompt wordt als code verzorgd.
- Een verse agent voor elke ronde werkt beter dan een die wacht.
- Een instructie kan worden genegeerd; een controle in de code niet.
- Beoordeel een agent op wat hij opleverde, niet op hoe druk hij lijkt.
- Elke agent moet draaien waar een mens hem kan zien en stoppen.
- Wees niet afhankelijk van één AI-aanbieder: één opgebruikte weeklimiet zette onze hele vloot stil.
- Agenten zijn het meest overtuigend wanneer ze ongelijk hebben: vraag om het bewijs, niet om de samenvatting.
- Rebase elke 5 minuten, ook op een featurebranch, omdat iedereen door blijft pushen naar de hoofdtak.

**Reviews en kwaliteit**

- De auteur reviewt nooit zijn eigen wijziging; een agent van een andere aanbieder doet dat.
- Kleine wijzigingen doorstaan de review; grote komen terug.
- Na twee mislukte reviews herschrijf je de wijziging in plaats van haar een derde keer op te lappen.
- Een test die zonder de wijziging nooit faalde bewijst niets.
- Een test die af en toe faalt is een echte fout, geen pech.
- Een oplossing voor één geval moet de vergelijkbare gevallen noemen die zij niet dekt.
- “Klaar” betekent live en gecontroleerd, niet “de code is geschreven”.

**Snelheid**

- Meet waar de tijd heen gaat voordat je iets repareert.
- De voor de hand liggende oorzaak is vaak de verkeerde: het traceren van een trage opdracht bracht die van 60 seconden naar ongeveer 1.
- Een kapotte hoofdtak houdt iedereen tegen, dus herstel die vóór al het andere.
- Goedkope controles vóór het versturen van code besparen uren: 42 mislukte runs op één dag waren maar zes fouten.
- Breng voltooide wijzigingen naast elkaar uit, niet een voor een achter elkaar.
- Meer agenten betekent niet meer snelheid: reviews, tests en machines worden de wachtrij.
- De belastingmeting van een machine komt laat binnen, dus start zware taken één voor één.

**Het werk aansturen**

- Prioriteit 1 betekent nu: de laagst lopende taak maakt plaats.
- Bouw het eenvoudigste waarnaar werd gevraagd.
- Niet elke wens hoeft een functie te worden.
- Laat agenten de kleine dingen beslissen en vraag een mens alleen om de belangrijke.
- Vraag een mens met een formulier om aan te klikken, niet met een lange tekst.
- Twee coördinatoren voor één beslissing heffen elkaar op.
- Bespreek in berichten, maar leg elke beslissing en haar status vast in een issue.
- Een discussie heeft vanaf het begin een geschreven doel nodig.

**Veiligheid**

- Een goedkeuring telt alleen wanneer je kunt bewijzen wie haar gaf: een agent schreef ooit zijn eigen goedkeuring.

**Draaiende houden**

- Alles herstart op een dag, dus de status van het werk hoort in bestanden, niet in het geheugen van een agent.
- Schrijf elke regel op één plek: kopieën zeggen al snel verschillende dingen.
- Een verbetering zonder een limiet die haar bewaakt wordt bij de volgende wijziging ongedaan gemaakt.

Overview deck: [bg](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-bg.pdf) · [el](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-el.pdf) · [en](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-en.pdf) · [es](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-es.pdf) · [et](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-et.pdf) · [fi](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-fi.pdf) · [he](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-he.pdf) · [lt](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lt.pdf) · [lv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lv.pdf) · [mk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-mk.pdf) · [nl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-nl.pdf) · [pl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-pl.pdf) · [ro](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ro.pdf) · [ru](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ru.pdf) · [sk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sk.pdf) · [sr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sr.pdf) · [sv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sv.pdf) · [tr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-tr.pdf) · [uk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-uk.pdf)

[Spool Hub](https://spool-hub.ai/nl/blog/2026-11-27-what-the-spool-hub-actually-is) is open source (GNU AGPL v3): host zelf vanaf [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl), of [bestel een privéwerkruimte](https://spool-hub.ai/checkout/private-workspace) op uw eigen VM.

Wil je meer weten over het project? [Neem contact met mij op](https://csitea.net/en/#contact).
