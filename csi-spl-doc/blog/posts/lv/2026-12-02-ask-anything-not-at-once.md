---
id: 2026-12-02-ask-anything-not-at-once
lang: lv
type: news
title: "No spool-hub var prasīt jebko, bet nevar dabūt visu UZREIZ ... pagaidām"
summary: "Spool-Hub darbina MI aģentus 24/7, bet ierobežoti datori un kvotas liek darbus prioritātes rindā — lietotāja pilnā kontrolē."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: a-930
agy_review: a-930
tags: [spool-hub, agents, queue, automation, open-source]
draft: true
---
Spool-Hub darbina MI aģentus 24/7, lai aparatūra būtu noslogota — galalietotāja pilnā kontrolē.

Aktīvie **Diskusijas cikli** (8 000 rakstzīmju uzvednes, 11 trigeri, stundu/dienu grafiki, 12 palaišanas/stundā) un izkliedēti WebSocket ilgumi (4–5 min) ar pieaugošām pārslēgšanās pauzēm līdzsvaro pieprasījumu; **Plānotajiem uzdevumiem** glabātuve un fiksētās darbības jau ir gatavas (MI palaišanas, cron un saskarne plānā). Pieprasījums pārsniedz resursus un kvotas, tāpēc darbi stājas rindā — pagaidām.

## 1. 📬 No ziņas līdz sadalītam darbam

**Sadales nomas turētājs** pārņem ziņas (3 min mērķis, atliktā pārņemšana pēc 5 min), atbild vai ieliek līniju rindā un vada pavedienu. **Orķestrators** lemj, izvieto/rotē līnijas, slēdz darbus un veic ierobežotus produkcijas soļus. Darbs dalās **epikā**, **git specifikācijā** un **vienā problēmā katrai līnijai** (nevienas bez epika un specifikācijas; viens mazs uzdevums/worktree).

## 2. 🚦 Rinda, slodze, kvotas un darbvietas

Pieprasījumi kārtojas pēc **(1) diskusijas prioritātes (`1`–`5`, noklusējums `3`)**, **(2) klases** (`ci`, `urgent`/`bypass`, `refactor`, `bug`, `feature`) un **(3) gaidīšanas laika**.

Līnijas startē veselos datoros zem **kodolu slodzes mērķa** (ar CI aizņemtie ņem mazāk), **40 aģentu logiem**, **dinamiskas ikdienas slodzes sadales pa darbvietām** un **nedēļas piegādātāju kvotām** (90% noklusējums; 95% grok/pārskats; rezerve pēc **2 neveiksmīgiem mēģinājumiem**). Palīgi seko vecāka prioritātei (`3,2,1,0,0`); P1 priekšroka ir aprakstīta, bet vēl nav pieslēgta.

## 3. 🌙 Nakts refaktorēšana, ātras dienas funkcijas

Refaktorēšana un kļūdu labošana notiek nepārtraukti, refaktorēšanu atstājot naktij, lai dienas aparatūra ātri būvētu, pārbaudītu un piegādātu funkcijas. 24h joslas: **20–30% refaktorēšana, 20–30% kļūdas, 40–100% funkcijas**; dienā (07:00–20:00 `Europe/Berlin`): **10–20% / 15–20% / 60%+** plus darbdienu refaktorēšanas pauze (08:00–20:00); naktī (20:00–07:00): **40–60% refaktorēšana, 30–40% kļūdas**.

## 4. 🎛️ Apturēt, diss un arhivēt

**Apturēt** aptur atbildes, aiztur rindas pieprasījumus, saglabā nepabeigtu darbu, atzīmē problēmas `onhold` un atbrīvo līnijas līdz **Atsākt**; `diss` atmet problēmas; **Arhivēt** atzīmē atvērtās problēmas `diss`, atbrīvojot līnijas. Produkcijas izvietošana gaida cilvēka GO.

## 5. 👀 Vadība no Līnijām

**Pārraudzība → Līnijas** (`Stāvoklis = Rindā`) rāda **Diskusija**, **Problēmas**, **`vieta`** (`n/total`) un **prioritāti `1`–`5`** (kārtots pēc prioritātes, `vieta`). Saglabāšana uzreiz pārlasa rindu (`"Prioritāte 2 saglabāta; rinda tiek nolasīta vēlreiz"`). Bez prioritātes lemj MI — piepildot orķestratora/dispečera konteksta logus un dedzinot žetonus bez rezultāta.

## 6. ⏳ Labi sakārtota laika mašīna

Spool-Hub kļūst par labi sakārtotu laika mašīnu: pierakstiet visu, ko vēlaties, tad uzraugiet un šķirojiet diskusijas un problēmas, lai vadītu vēlmju īstenošanu — pēc personīgā moto:

01. sapņot
02. zināt, ko vēlies
03. patiesi to vēlēties
04. apņemties, ieguldīt laiku un naudu
05. zināt, kā to izdarīt
06. prast to izdarīt
07. tiešām to izdarīt
08. nenožēlot izdarīto
09. doties tālāk

## 🎯 Secinājums

Kontrole paliek jūsu rokās — MI parūpējas par detaļām.

Spool Hub ir atvērtā koda (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl).

operated by [Csitea Oy AB](https://csitea.net)
