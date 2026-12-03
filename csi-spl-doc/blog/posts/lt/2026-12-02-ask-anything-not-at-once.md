---
id: 2026-12-02-ask-anything-not-at-once
lang: lt
type: news
title: "Iš spool-hub galite paprašyti bet ko, bet negalite gauti visko IŠ KARTO ... kol kas"
summary: "Spool-Hub vykdo DI agentus 24/7, bet ribotos mašinos ir kvotos rikiuoja darbus prioritetų eilėje — visiškai kontroliuojant naudotojui."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: a-930
agy_review: a-930
tags: [spool-hub, agents, queue, automation, open-source]
draft: true
---
Spool-Hub vykdo DI agentus 24/7, kad įranga nuolat dirbtų — visiškai kontroliuojant galutiniam naudotojui.

Veikiantys **Diskusijos ciklai** (8 000 simbolių užklausos, 11 paleidiklių, valandiniai/dieniniai tvarkaraščiai, 12 paleidimų/val.) ir atsitiktinė WebSocket trukmė (4–5 min.) su didėjančiais pakartotinio jungimosi intervalais subalansuoja apkrovą; **Suplanuotos užduotys** turi saugyklą ir fiksuotus veiksmus (DI paleidimai, cron ir sąsaja planuojami). Poreikis viršija ribotas mašinas ir kvotas, todėl darbai stoja į eilę — kol kas.

## 1. 📬 Nuo įrašo iki padalinto darbo

**Skirstymo nuomos turėtojas** perima įrašus (3 min. tikslas, atidėtas perėmimas po 5 min.), atsako arba įtraukia liniją į eilę ir veda temą. **Orkestratorius** sprendžia, paskirsto/keičia linijas, užbaigia darbus ir vykdo ribotus gamybos veiksmus. Darbas skaidomas į **epą**, **git specifikaciją** ir **po vieną problemą linijai** (jokios be epo ir specifikacijos; viena maža užduotis/worktree).

## 2. 🚦 Eilė, apkrova, kvotos ir darbo sritys

Užklausos rikiuojamos pagal **(1) aptarimo prioritetą (`1`–`5`, numatytasis `3`)**, **(2) klasę** (`ci`, `urgent`/`bypass`, `refactor`, `bug`, `feature`) ir **(3) laukimo laiką**.

Linijos startuoja sveikose mašinose neviršijant **branduolių apkrovos tikslo** (CI apkrautos ima mažiau), **40 agentų langų**, **dinaminio kasdienio apkrovos paskirstymo pagal darbo sritį** ir **savaitinių tiekėjų kvotų** (90% numatytoji; 95% grok/peržiūra; atsarginis po **2 nesėkmingų bandymų**). Pagalbininkai seka tėvinį prioritetą (`3,2,1,0,0`); P1 perėmimas aprašytas, dar neprijungtas.

## 3. 🌙 Naktinis refaktoringas, greitos dienos funkcijos

Refaktoringas ir klaidų taisymas vyksta nuolat, o refaktoringas keliamas į naktį, kad dienos įranga greitai kurtų, tikrintų ir diegtų funkcijas. 24 val. juostos: **20–30% refaktoringas, 20–30% klaidos, 40–100% funkcijos**; dieną (07:00–20:00 `Europe/Berlin`): **10–20% / 15–20% / 60%+** bei darbo dienų refaktoringo pauzė (08:00–20:00); naktį (20:00–07:00): **40–60% refaktoringas, 30–40% klaidos**.

## 4. 🎛️ Pristabdyti, diss ir archyvuoti

**Pristabdyti** sustabdo atsakymus, sulaiko eilės užklausas, išsaugo nebaigtą darbą, pažymi problemas `onhold` ir atlaisvina linijas iki **Tęsti**; `diss` atmeta problemas; **Archyvuoti** pažymi atviras problemas `diss` ir atlaisvina linijas. Gamybos diegimai laukia žmogaus GO.

## 5. 👀 Valdymas iš Linijų

**Stebėsena → Linijos** (`Būsena = Eilėje`) rodo **Aptarimas**, **Problemos**, **`vieta`** (`n/total`) ir **prioritetą `1`–`5`** (rikiuota pagal prioritetą, `vieta`). Išsaugojus eilė iškart perskaitoma (`"Prioritetas 2 išsaugotas; eilė skaitoma iš naujo"`). Be prioriteto sprendžia DI — užpildydamas orkestratoriaus/skirstytojo konteksto langus ir degindamas žetonus be rezultato.

## 6. ⏳ Gerai sutvarkyta laiko mašina

Spool-Hub tampa gerai sutvarkyta laiko mašina: užrašykite viską, ko norite, tada stebėkite ir rūšiuokite aptarimus bei problemas savo norų įgyvendinimui valdyti — vedami asmeninio šūkio:

01. svajoti
02. žinoti, ko nori
03. tikrai to norėti
04. įsipareigoti, investuoti laiko ir pinigų
05. žinoti, kaip tai padaryti
06. sugebėti tai padaryti
07. iš tikrųjų tai padaryti
08. nesigailėti tai padarius
09. judėti toliau

## 🎯 Išvada

Valdymas lieka jūsų rankose — DI pasirūpina detalėmis.

Spool Hub yra atvirojo kodo (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl).

operated by [Csitea Oy AB](https://csitea.net)
