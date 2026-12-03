---
id: 2026-12-02-ask-anything-not-at-once
lang: sk
type: news
title: "Od spool-hubu môžete chcieť čokoľvek, ale nemôžete mať všetko NARAZ ... zatiaľ"
summary: "Spool-Hub spúšťa AI agentov 24/7, no obmedzené stroje a kvóty radia prácu do prioritného frontu — pod plnou kontrolou používateľa."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: a-930
agy_review: a-930
tags: [spool-hub, agents, queue, automation, open-source]
draft: true
---
Spool-Hub spúšťa AI agentov 24/7, aby hardvér zostal vyťažený—pod plnou kontrolou koncového používateľa.

**Slučky diskusie** (prompty do 8000 znakov, 11 spúšťačov, hodinové/denné plány, 12 spustení/hod.) a rozptýlená životnosť WebSocket (4–5 min) s oneskorením pripojenia vyrovnávajú záťaž; **Plánované úlohy** majú úložisko a pevné akcie (AI, cron, UI v pláne). Dopyt prevyšuje stroje a kvóty, takže práca čaká—zatiaľ.

## 1. 📬 Od príspevku k rozdelenej práci

**Držiteľ dispečerského prenájmu** preberá príspevky (cieľ 3 min, odložené po 5 min), odpovedá alebo zaradí linku a vedie vlákno. **Orchestrátor** rozhoduje, umiestňuje/rotuje linky, uzatvára prácu a vykonáva obmedzené produkčné kroky. Práca sa krája na **epik**, **git špecifikáciu** a **úlohu na linku** (žiadna bez epiku/špecifikácie; jedna malá úloha/worktree).

## 2. 🚦 Front, záťaž, kvóty a pracovné priestory

Požiadavky sa radia podľa **(1) priority diskusie (`1`–`5`, predvolene `3`)**, **(2) triedy** (`ci`, `urgent`/`bypass`, `refactor`, `bug`, `feature`) a **(3) času v rade**.

Linky štartujú na zdravých strojoch pod **cieľovou záťažou jadier** (CI-vyťažené berú menej), **40 okien agentov**, **dynamickým denným rozdelením záťaže na pracovný priestor** a **týždennými kvótami** (90% predvolene; 95% grok/kontrola; záložný po **2 neúspešných pokusoch**). Pomocníci dedia prioritu rodiča (`3,2,1,0,0`); prednosť P1 je špecifikovaná, nezapojená.

## 3. 🌙 Nočný refaktoring, rýchle denné funkcie

Refaktoring a opravy chýb bežia nepretržite, pričom refaktoring prebieha v noci, aby denný hardvér rýchlo staval, overoval a nasadzoval funkcie. 24h pásma: **20–30% refaktoring, 20–30% chyby, 40–100% funkcie**; cez deň (07:00–20:00 `Europe/Berlin`): **10–20%/15–20%/60%+** plus pracovnodňová pauza (08:00–20:00); v noci (20:00–07:00): **40–60% refaktoring, 30–40% chyby**.

## 4. 🎛️ Pozastaviť, diss a archivovať

**Pozastaviť** zastaví odpovede, podrží čakajúce požiadavky, uloží rozpracovanú prácu, nastaví úlohy `onhold` a uvoľní linky do **Pokračovať**; `diss` ruší úlohy; **Archivovať** označí otvorené `diss`, uvoľňujúc linky. Produkcia čaká na ľudské GO.

## 5. 👀 Riadenie z Liniek

**Monitorovanie → Linky** (`Stav = V poradí`) zobrazuje **Diskusia**, **Úlohy**, **`poz.`** (`n/total`) a **prioritu `1`–`5`** (podľa priority, `poz.`). Uloženie okamžite znova načíta front (`"Priorita 2 uložená; front sa číta znova"`). Bez priority rozhoduje AI—zapĺňa kontextové okná orchestrátora/dispečera a spaľuje tokeny bez výsledku.

## 6. ⏳ Dobre zorganizovaný stroj času

Spool-Hub sa mení na dobre zorganizovaný stroj času: zapíšte všetko, čo chcete, potom sledujte a triedte diskusie a úlohy na riadenie doručenia—podľa osobného motta:

01. snívať
02. vedieť, čo chceš
03. naozaj to chcieť
04. zaviazať sa, investovať čas a peniaze
05. vedieť, ako na to
06. dokázať to urobiť
07. naozaj to urobiť
08. neľutovať, že si to urobil
09. ísť ďalej

## 🎯 Záver

Vy máte kontrolu—AI sa postará o detaily.

Spool Hub je open source (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl).

operated by [Csitea Oy AB](https://csitea.net)
