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
Spool-Hub draait AI-agenten 24/7 zodat hardware actief blijft—met de eindgebruiker aan het stuur.

Actieve **Discussielussen** (prompts tot 8.000 tekens, 11 triggers, uur-/dagschema's, 12 runs/uur) en jitter op WebSocket-verbindingen (4–5 min) met herverbindings-backoffs spreiden de vraag; **Geplande taken** hebben opslag en vaste acties klaar (AI-runs, cron, UI gepland). De vraag overstijgt machines en quota, dus werk gaat in de wachtrij—voorlopig.

## 1. 📬 Van bericht naar opgedeeld werk

De **dispatch-leasehouder** pakt berichten op (3-min doel, uitgesteld na 5 min), antwoordt of zet een baan in de wachtrij en beheert de draad. De **orchestrator** beslist, plaatst/roteert banen, sluit werk af en draait beperkte productiestappen. Werk wordt opgedeeld in **epic**, **git-spec** en **één kwestie per baan** (geen kwestie zonder epic/spec; één kleine taak/worktree).

## 2. 🚦 Wachtrij, belasting, quota en werkruimten

Verzoeken staan op volgorde van **(1) besprekingsprioriteit (`1`–`5`, standaard `3`)**, **(2) klasse** (`ci`, `urgent`/`bypass`, `refactor`, `bug`, `feature`) en **(3) wachttijd**.

Banen starten op gezonde machines onder **kernbelastingsdoel** (CI-drukke nemen minder), **40 agentvensters**, **dynamische dagelijkse belastingverdeling per werkruimte** en **wekelijkse aanbiederquota** (90% standaard; 95% grok/review; terugval na **2 mislukte pogingen**). Helpers volgen ouderprioriteit (`3,2,1,0,0`); P1-voorrang is gespecificeerd, nog niet gekoppeld.

## 3. 🌙 Nachtelijke refactoring, snelle functies overdag

Refactoring en bugfixes draaien continu, met refactoring 's nachts zodat hardware overdag snel functies bouwt, verifieert en uitrolt. 24-uursbanden: **20–30% refactoring, 20–30% bugs, 40–100% functies**; overdag (07:00–20:00 `Europe/Berlin`): **10–20%/15–20%/60%+** plus werkdag-refactorstop (08:00–20:00); 's nachts (20:00–07:00): **40–60% refactoring, 30–40% bugs**.

## 4. 🎛️ Pauzeren, diss en archiveren

**Pauzeren** stopt antwoorden, houdt wachtrijverzoeken vast, maakt snapshots van open werk, zet kwesties `onhold` en maakt banen vrij tot **Hervatten**; `diss` verwerpt kwesties; **Archiveren** markeert open kwesties `diss` en maakt banen vrij. Productie-uitrollen wachten op menselijke GO.

## 5. 👀 Sturen vanuit Banen

**Systeembewaking → Banen** (`Status = In wachtrij`) toont **Bespreking**, **Kwesties**, **`pos.`** (`n/total`) en **prioriteit `1`–`5`** (gesorteerd op prioriteit, `pos.`). Opslaan leest de wachtrij direct opnieuw (`"Prioriteit 2 opgeslagen; de wachtrij wordt opnieuw gelezen"`). Zonder prioriteit beslist de AI—contextvensters lopen vol en tokens verbranden zonder vooruitgang.

## 6. ⏳ Een goed georganiseerde tijdmachine

Spool-Hub wordt een goed georganiseerde tijdmachine: schrijf alles op wat je wilt, volg en triageer besprekingen en kwesties om de levering te sturen—geleid door een persoonlijk motto:

01. dagdromen
02. weten wat je wilt
03. het echt willen
04. je committeren, tijd en geld investeren
05. weten hoe je het doet
06. het kunnen doen
07. het echt doen
08. geen spijt hebben dat je het deed
09. doorgaan

## 🎯 Conclusie

Jij houdt de controle—de AI regelt de details.

Spool Hub is open source (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl).

operated by [Csitea Oy AB](https://csitea.net)
