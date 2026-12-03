---
id: 2026-12-02-ask-anything-not-at-once
lang: fi
type: news
title: "Voit pyytää spool-hubilta mitä tahansa, mutta et voi saada kaikkea KERRALLA ... ainakaan vielä"
summary: "Spool-Hub ajaa tekoälyagentteja 24/7, mutta rajalliset koneet ja kiintiöt vievät työn prioriteettijonoon — käyttäjän täydessä hallinnassa."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: a-930
agy_review: a-930
tags: [spool-hub, agents, queue, automation, open-source]
draft: true
---
Spool-Hub ajaa tekoälyagentteja 24/7, jotta laitteisto pysyy työssä — loppukäyttäjän täydessä hallinnassa.

Käytössä olevat **Keskustelusilmukat** (8 000 merkin kehotteet, 11 liipaisinta, tunti-/päiväaikataulut, 12 ajoa/tunti) ja hajautetut WebSocket-eliniät (4–5 min) uudelleenyhdistämisviiveineen tasaavat kysyntää; **Ajastetuissa tehtävissä** tallennus ja kiinteät toiminnot ovat valmiit (tekoälyajot, cron ja käyttöliittymä suunnitteilla). Kysyntä ylittää koneet ja kiintiöt, joten työ jonottaa — toistaiseksi.

## 1. 📬 Viestistä pilkotuksi työksi

**Jakeluvuokran haltija** ottaa viestit vastaan (3 min tavoite, viivästetty otto 5 min jälkeen), vastaa tai jonottaa kaistan ja vastaa ketjusta. **Orkestroija** päättää, sijoittaa/kierrättää kaistoja, sulkee työt ja ajaa rajatut tuotantovaiheet. Työ pilkotaan **epiciin**, **git-speksiin** ja **yhteen asiaan per kaista** (ei yhtään ilman epiciä ja speksiä; yksi pieni tehtävä/worktree).

## 2. 🚦 Jono, kuorma, kiintiöt ja työtilat

Pyynnöt jonottavat järjestyksessä **(1) keskustelun prioriteetti (`1`–`5`, oletus `3`)**, **(2) luokka** (`ci`, `urgent`/`bypass`, `refactor`, `bug`, `feature`) ja **(3) jonotusaika**.

Kaistat käynnistyvät terveillä koneilla **ydinkuormatavoitteen** (CI-kuormitetut ottavat vähemmän), **40 agentti-ikkunan**, **työtilakohtaisen päivittäisen dynaamisen kuormanjaon** ja **viikoittaisten toimittajakiintiöiden** rajoissa (90% oletus; 95% grok/katselmointi; varavaihtoehto **2 epäonnistuneen yrityksen** jälkeen). Apurit seuraavat vanhemman prioriteettia (`3,2,1,0,0`); P1-etuajo-oikeus on speksattu, ei vielä kytketty.

## 3. 🌙 Yörefaktorointi, nopeat päiväominaisuudet

Refaktorointi ja virheenkorjaus pyörivät jatkuvasti, mutta refaktorointi ajetaan yöllä, jotta päivälaitteisto rakentaa, varmistaa ja julkaisee ominaisuuksia nopeasti. 24h-kaistat: **20–30% refaktorointi, 20–30% virheet, 40–100% ominaisuudet**; päivällä (07:00–20:00 `Europe/Berlin`): **10–20% / 15–20% / 60%+** sekä arkipäivien refaktorointitauko (08:00–20:00); yöllä (20:00–07:00): **40–60% refaktorointi, 30–40% virheet**.

## 4. 🎛️ Keskeytä, diss ja arkistoi

**Keskeytä** pysäyttää vastaukset, pidättää jonopyynnöt, taltioi keskeneräisen työn, merkitsee asiat `onhold`-tilaan ja vapauttaa kaistat **Jatka**-komentoon asti; `diss` hylkää asiat; **Arkistoi** merkitsee avoimet asiat `diss` ja vapauttaa kaistat. Tuotantoviennit odottavat ihmisen GO-lupaa.

## 5. 👀 Ohjaus Kaistat-näkymästä

**Valvonta → Kaistat** (`Tila = Jonossa`) listaa **Keskustelu**, **Asiat**, **`sij.`** (`n/total`) ja **prioriteetin `1`–`5`** (lajiteltu prioriteetin ja `sij.` mukaan). Tallennus lukee jonon heti uudelleen (`"Prioriteetti 2 tallennettu; jono luetaan uudelleen"`). Ilman prioriteettia tekoäly päättää — täyttäen orkestroijan/jakelijan konteksti-ikkunat ja polttaen tokeneita tuloksetta.

## 6. ⏳ Hyvin järjestetty aikakone

Spool-Hub muuttuu hyvin järjestetyksi aikakoneeksi: kirjoita ylös kaikki mitä haluat, seuraa ja priorisoi keskusteluja ja asioita ohjataksesi toiveidesi toteutumista — henkilökohtaisen moton ohjaamana:

01. haaveile
02. tiedä mitä haluat
03. halua sitä todella
04. sitoudu tekemään se, sijoita aikaa ja rahaa
05. tiedä miten se tehdään
06. osaa tehdä se
07. tee se oikeasti
08. ei katumusta tehdystä
09. jatka eteenpäin

## 🎯 Johtopäätös

Sinä pidät ohjat käsissäsi — tekoäly hoitaa yksityiskohdat.

Spool Hub on avointa lähdekoodia (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl).

operated by [Csitea Oy AB](https://csitea.net)
