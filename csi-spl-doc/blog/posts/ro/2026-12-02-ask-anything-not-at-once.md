---
id: 2026-12-02-ask-anything-not-at-once
lang: ro
type: news
title: "Poți cere orice de la spool-hub, dar nu poți avea totul DEODATĂ ... deocamdată"
summary: "Spool-Hub rulează agenți AI 24/7, dar serverele și cotele limitate pun munca într-o coadă de priorități — cu utilizatorul în control deplin."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: a-930
agy_review: a-930
tags: [spool-hub, agents, queue, automation, open-source]
draft: true
---
Spool-Hub rulează agenți AI 24/7 pentru a folosi hardware-ul—cu utilizatorul final în control deplin.

**Bucle ale discuției** active (prompturi 8.000 caractere, 11 declanșatoare, programări orare/zilnice, 12/oră) și WebSocket cu jitter (4–5 min) și reconectări progresive temperează cererea; **Sarcini programate** au stocare/acțiuni fixe (AI, cron, UI planificate). Cererea depășește serverele și cotele, deci munca stă la coadă—deocamdată.

## 1. 📬 De la postare la muncă împărțită

**Deținătorul delegării de dispecerat** preia postări (țintă 3 min, amânat la 5 min), răspunde sau pune linie în coadă și conduce firul. **Orchestratorul** decide, alocă/rotește linii, închide munca și execută pași restricționați de producție. Munca se împarte în **epic**, **specificație git** și **problemă/linie** (niciuna fără epic/specificație; sarcină/worktree).

## 2. 🚦 Coadă, încărcare, cote și spații

Cererile intră după **(1) prioritatea discuției (`1`–`5`, implicit `3`)**, **(2) clasă** (`ci`, `urgent`/`bypass`, `refactor`, `bug`, `feature`) și **(3) așteptare**.

Liniile pornesc pe servere sănătoase sub **ținta de încărcare** (cele cu CI preiau mai puțin), **40 ferestre de agenți**, **alocare zilnică dinamică a sarcinii pe spațiu de lucru** și **cote săptămânale** (90% implicit; 95% grok/revizie; rezervă după **2 eșecuri**). Ajutoarele urmează părintele (`3,2,1,0,0`); preempțiunea P1 e specificată, neconectată.

## 3. 🌙 Refactorizare nocturnă, funcții rapide ziua

Refactorizarea și remedierea rulează continuu, cu refactorizare noaptea ca hardware-ul diurn să construiască, verifice și livreze funcții rapid. Benzi 24h: **20–30% refactor, 20–30% erori, 40–100% funcții**; ziua (07:00–20:00 `Europe/Berlin`): **10–20%/15–20%/60%+** plus oprire lucrătoare (08:00–20:00); noaptea (20:00–07:00): **40–60% refactor, 30–40% erori**.

## 4. 🎛️ Întrerupe, diss și arhivare

**Întrerupe** oprește răspunsuri, reține cereri, salvează munca nesalvată, pune probleme `onhold` și eliberează linii până la **Reia**; `diss` renunță la probleme; **Arhivează** marchează deschise `diss`, eliberând linii. Producția așteaptă GO uman.

## 5. 👀 Control din Linii

**Monitorizare → Linii** (`Stare = În coadă`) listează **Discuție**, **Probleme**, **`poz.`** (`n/total`) și **prioritate `1`–`5`** (sortat: prioritate, `poz.`). Salvarea recitește coada imediat (`"Prioritatea 2 a fost salvată; coada este citită din nou"`). Fără prioritate decide AI—umplând ferestrele de context și arzând tokeni fără progres.

## 6. ⏳ Mașină a timpului bine organizată

Spool-Hub devine o mașină a timpului bine organizată: notează tot ce dorești, apoi urmărește și triază discuții și probleme pentru livrarea dorințelor—ghidat de un motto personal:

01. visează cu ochii deschiși
02. știi ce vrei
03. dorește-ți asta cu adevărat
04. asumă-ți, investește timp și bani
05. știi cum să o faci
06. poți să o faci
07. fă-o cu adevărat
08. fără regrete că ai făcut-o
09. mergi mai departe

## 🎯 Concluzie

Tu păstrezi controlul—AI gestionează detaliile.

Spool Hub e open source (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl).

operated by [Csitea Oy AB](https://csitea.net)
