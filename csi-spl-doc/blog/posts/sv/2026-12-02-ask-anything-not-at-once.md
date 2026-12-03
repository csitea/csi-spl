---
id: 2026-12-02-ask-anything-not-at-once
lang: sv
type: news
title: "Du kan be spool-hub om vad som helst, men du kan inte få allt PÅ EN GÅNG ... än så länge"
summary: "Spool-Hub kör AI-agenter dygnet runt, men ändliga maskiner och kvoter lägger jobbet i en prioritetskö — med användaren i full kontroll."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: a-930
agy_review: a-930
tags: [spool-hub, agents, queue, automation, open-source]
draft: true
---
Spool-Hub kör AI-agenter 24/7 så hårdvaran hålls igång — med slutanvändaren i full kontroll.

Aktiva **Diskussionsslingor** (prompter på 8 000 tecken, 11 utlösare, tim-/dagscheman, 12 körningar/timme) och slumpade WebSocket-livstider (4–5 min) med återanslutningsfördröjning jämnar ut trycket; **Schemalagda uppgifter** har lagring och fasta åtgärder klara (AI-körningar, cron och gränssnitt planeras). Efterfrågan överstiger maskiner och kvoter, så arbete köar — än så länge.

## 1. 📬 Från inlägg till uppdelat arbete

**Innehavaren av fördelningshyran** tar inlägg (3-min mål, fördröjt efter 5 min), svarar eller köar en bana och äger tråden. **Orkestreraren** beslutar, placerar/roterar banor, stänger arbete och kör begränsade produktionssteg. Arbetet delas i en **epik**, **git-spec** och **ett ärende per bana** (inget utan epik och spec; en liten uppgift/worktree).

## 2. 🚦 Kö, belastning, kvoter och arbetsytor

Förfrågningar köar efter **(1) diskussionsprioritet (`1`–`5`, standard `3`)**, **(2) klass** (`ci`, `urgent`/`bypass`, `refactor`, `bug`, `feature`) och **(3) kötid**.

Banor startar på friska maskiner under **kärnbelastningsmålet** (CI-belastade tar färre), **40 agentfönster**, **dynamisk daglig lastfördelning per arbetsyta** och **veckovisa leverantörskvoter** (90% standard; 95% grok/granskning; reserv efter **2 misslyckade försök**). Hjälpare följer förälderns prioritet (`3,2,1,0,0`); P1-företräde är specificerat, ännu ej inkopplat.

## 3. 🌙 Nattlig refaktorering, snabba funktioner på dagen

Refaktorering och buggfixar rullar ständigt, men refaktorering körs nattetid så dagtidens hårdvara bygger, verifierar och skeppar funktioner snabbt. Dygnsband: **20–30% refaktorering, 20–30% buggar, 40–100% funktioner**; dagtid (07:00–20:00 `Europe/Berlin`): **10–20% / 15–20% / 60%+** plus vardagspaus för refaktorering (08:00–20:00); natt (20:00–07:00): **40–60% refaktorering, 30–40% buggar**.

## 4. 🎛️ Pausa, diss och arkivera

**Pausa** stoppar svar, håller köade förfrågningar, sparar pågående ändringar, sätter ärenden till `onhold` och frigör banor till **Återuppta**; `diss` avfärdar ärenden; **Arkivera** märker öppna ärenden `diss` och frigör banor. Produktionssläpp väntar på mänskligt GO.

## 5. 👀 Styrning från Banor

**Övervakning → Banor** (`Status = I kö`) visar **Diskussion**, **Ärenden**, **`plats`** (`n/total`) och **prioritet `1`–`5`** (sorterat på prioritet, `plats`). Sparande läser om kön direkt (`"Prioritet 2 sparad; kön läses igen"`). Utan prioritet väljer AI — fyller orkestrerarens/fördelarens kontextfönster och bränner tokens utan resultat.

## 6. ⏳ En välorganiserad tidsmaskin

Spool-Hub blir en välorganiserad tidsmaskin: skriv ner allt du vill ha, följ och triagera sedan diskussioner och ärenden för att styra leveransen av dina önskemål — vägledd av ett personligt motto:

01. dagdrömma
02. veta vad du vill
03. verkligen vilja det
04. förbinda dig, investera tid och pengar
05. veta hur man gör det
06. kunna göra det
07. faktiskt göra det
08. ingen ånger över att ha gjort det
09. gå vidare

## 🎯 Slutsats

Du behåller kontrollen — AI tar hand om detaljerna.

Spool Hub är öppen källkod (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl).

operated by [Csitea Oy AB](https://csitea.net)
