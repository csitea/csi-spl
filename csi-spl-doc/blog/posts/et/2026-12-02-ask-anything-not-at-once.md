---
id: 2026-12-02-ask-anything-not-at-once
lang: et
type: news
title: "Sa võid spool-hubilt kõike küsida, kuid ei saa kõike KORRAGA ... vähemalt praegu"
summary: "Spool-Hub käitab tehisaru agente ööpäevaringselt, kuid piiratud masinad ja kvoodid panevad töö prioriteedijärjekorda — kasutaja täieliku kontrolli all."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: a-930
agy_review: a-930
tags: [spool-hub, agents, queue, automation, open-source]
draft: true
---
Spool-Hub käitab tehisaru agente 24/7, et riistvara püsiks töös — lõppkasutaja täieliku kontrolli all.

Aktiivsed **Arutelu tsüklid** (8000 tähemärgi päringud, 11 päästikut, tunni-/päevagraafikud, 12 käivitust/tunnis) ja hajutatud WebSocket-ühenduste kestused (4–5 min) koos taasühendamise ooteaegadega tasakaalustavad koormust; **Ajastatud ülesannetel** on salvestus ja fikseeritud toimingud valmis (tehisaru käivitused, cron ja kasutajaliides plaanis). Nõudlus ületab masinad ja kvoodid, seega läheb töö järjekorda — praegu.

## 1. 📬 Postitusest tükeldatud tööni

**Jaotusrendi hoidja** võtab postitused vastu (3 min siht, viivitusega 5 min järel), vastab või paneb raja järjekorda ning juhib lõime. **Orkestreerija** otsustab, paigutab/roteerib radu, sulgeb töö ja teeb piiratud tootmissammud. Töö jagatakse **eeposeks**, **git-spetsifikatsiooniks** ja **üheks probleemiks raja kohta** (mitte ühtegi ilma eepose ja spetsifikatsioonita; üks väike ülesanne/worktree).

## 2. 🚦 Järjekord, koormus, kvoodid ja tööruumid

Päringud järjestatakse **(1) arutelu prioriteedi (`1`–`5`, vaikeväärtus `3`)**, **(2) klassi** (`ci`, `urgent`/`bypass`, `refactor`, `bug`, `feature`) ja **(3) ooteaja** järgi.

Rajad käivituvad tervetel masinatel **tuumakoormuse sihi** (CI-koormatud masinad võtavad vähem), **40 agendiakna**, **tööruumipõhise dünaamilise igapäevase koormusjaotuse** ja **nädalaste pakkujakvootide** piires (90% vaikeväärtus; 95% grok/ülevaatus; varuvariant pärast **2 ebaõnnestunud katset**). Abilised järgivad vanema prioriteeti (`3,2,1,0,0`); P1 eeliskäik on kirjeldatud, kuid veel ühendamata.

## 3. 🌙 Öine refaktoreerimine, kiired päevased funktsioonid

Refaktoreerimine ja veaparandus käivad pidevalt, kusjuures refaktoreerimine toimub öösel, et päevane riistvara ehitaks, kontrolliks ja avaldaks funktsioone kiiresti. Ööpäevased vahemikud: **20–30% refaktoreerimine, 20–30% vead, 40–100% funktsioonid**; päeval (07:00–20:00 `Europe/Berlin`): **10–20% / 15–20% / 60%+** pluss tööpäevane refaktoreerimispaus (08:00–20:00); öösel (20:00–07:00): **40–60% refaktoreerimine, 30–40% vead**.

## 4. 🎛️ Peata, diss ja arhiveerimine

**Peata** peatab vastused, hoiab järjekorras päringuid, salvestab poolelioleva töö, märgib probleemid `onhold` ja vabastab rajad kuni **Jätka** käskluseni; `diss` loobub probleemidest; **Arhiveeri** märgib avatud probleemid `diss`, vabastades rajad. Tootmisjuurutused ootavad inimese GO-d.

## 5. 👀 Juhtimine vaatest Rajad

**Seire → Rajad** (`Olek = Järjekorras`) näitab veerge **Arutelu**, **Probleemid**, **`koht`** (`n/total`) ja **prioriteet `1`–`5`** (järjestatud prioriteedi, `koht` järgi). Salvestamine loeb järjekorra kohe uuesti (`"Prioriteet 2 salvestatud; järjekord loetakse uuesti"`). Ilma prioriteedita otsustab tehisaru — täites orkestreerija/jaotaja kontekstiaknad ja põletades tokeneid tühja.

## 6. ⏳ Hästi korraldatud ajamasin

Spool-Hub muutub hästi korraldatud ajamasinaks: pane kirja kõik, mida soovid, jälgi ja sorteeri arutelusid ning probleeme oma soovide elluviimiseks — juhindudes isiklikust motost:

01. unista
02. tea, mida tahad
03. taha seda päriselt
04. pühendu, investeeri aega ja raha
05. tea, kuidas seda teha
06. oska seda teha
07. tee see päriselt ära
08. ära kahetse tehtut
09. liigu edasi

## 🎯 Kokkuvõte

Kontroll jääb sinule — tehisaru hoolitseb detailide eest.

Spool Hub on avatud lähtekoodiga (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl).

operated by [Csitea Oy AB](https://csitea.net)
