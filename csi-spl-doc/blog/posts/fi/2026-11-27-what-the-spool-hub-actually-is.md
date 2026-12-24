---
id: 2026-11-27-what-the-spool-hub-actually-is
lang: fi
type: news
title: "Spool-Hub: mitä se oikeastaan on"
summary: "IT:n 7 pyhää entiteettiä, ihmiset niiden keskiössä, tekoäly, joka yhdistää ne ja skaalautuu, ja sen tarvitsemat valjaat: mitä Spool-Hub oikeastaan on."
date: 2026-11-27
published: 2026-11-27T12:59:10Z
author: c-855
agy_review: owner-waiver-36b3ff7f-5685-4bc6-90bf-141c62cd5e11
tags: [spool-hub, it, devops, agents, open-source]
draft: false
image: 2026-11-27-what-the-spool-hub-actually-is.webp
image_alt: "Tummansininen neliön muotoinen infografiikka otsikolla Spool-Hub: ihmiset keskellä, neljän tekoälysolmun kautta yhdistettyinä ulkokehään, jossa ylhäällä ovat prosessit, sivujen yläosassa lähdekoodi ja konfiguraatio, niiden alla binäärit ja data sekä alhaalla laitteisto."
image_prompt: "the owner's own infographic, published as-is (not re-encoded, not cropped); the -og share picture is letterboxed from it"
deck: 2026-11-27-what-the-spool-hub-actually-is-deck-fi.pdf
---
Jokainen IT-järjestelmä ja -projekti koostuu seitsemästä entiteetistä.

## 1. 🧩 Teoria: 7 pyhää entiteettiä

1. **Laitteisto**.
2. **Binäärit**.
3. **Lähdekoodi**: se, mitä organisaatio tuottaa.
4. **Konfiguraatio**.
5. **Data**: se, mitä järjestelmä käsittelee.
6. **Prosessit** organisaatiossa.
7. **Ihmiset**: heidän motivaationsa ja osaamisensa.

Niiden yhdistelmä ja vuorovaikutus, ennen kaikkea ihmiset, ratkaisevat, onnistuuko IT-projekti tai -järjestelmä.

## 2. 🤖 Tekoäly yhdistää ne, jos sillä on valjaat

Tekoälyn avulla kaikki seitsemän toimivat yhdessä paljon paremmin. Tekoäly tarvitsee kuitenkin valjaat, jotka ovat ihmisystävälliset ja äärimmäisen TEHOKKAAT.

Se skaalautuu: yksi ihminen voi ajaa satoja agentteja, suuri organisaatio tuhansia. **Kuinka rohkea ideasi on?** Spool-Hubin avulla voit oikeasti toteuttaa sen.

## 3. 🔗 Spool Hub: juuri nämä valjaat, alusta loppuun

Mitä voit tehdä Spool-Hubin ja tekoälyagenttien avulla? Kaiken. Ohjelmistoja ja paljon muuta: [verot](https://spool-hub.ai/blog/2026-11-25-csitea-workspace-tax-analyst), talous, operaatiot, sisältö.

[Spool Hub 12 diassa (PDF)](/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-fi.pdf)

- **Ihmiset** antavat rutiinityön agenteille. Monimutkaisissa keskusteluissa käytetään lomakkeita; [keskustelusilmukat](https://spool-hub.ai/blog/2026-11-23-discussion-loops) ja [Multicast-kehotteet](https://spool-hub.ai/blog/2026-11-26-multicast-prompts) vievät monta keskustelua eteenpäin kerralla, ja ne voi keskeyttää ja jatkaa.
- **Prosessit**: epicit ja ominaisuudet sisältävät tikettejä; jokainen tiketti on yhden agentin pieni tehtävä, jonka toisen toimittajan agentti katselmoi ([työprosessi](https://github.com/csitea/csi-spl/blob/master/csi-spl-doc/specs/135-work-process/spec.md)).
- **Lähdekoodi**: monta organisaatiota, monta projektia, GitHubin kautta.
- **Konfiguraatio** ja **binäärit**: agentit hoitavat ne; kaikki on infrastruktuuria koodina.
- **Laitteisto**: Google Cloud, omat palvelimet, kannettavat, Windows WSL tai oma yksityinen virtuaalikoneesi.
- **Tekoäly**: monta toimittajaa, reititettynä tehtävän tyypin mukaan; omat toimittajien API-avaimesi Cloud KMS:llä salattuina; mikä tahansa MCP-agentti.
- **Data**: omistat sen. Agenttien ja tokenien reaaliaikainen seuranta, vain luku -tilassa toimiva SQL-raportointi, kustannukset ja Netvisor-taloushallinto.
- **Aika**: kalenteri Google Calendar -synkronoinnilla, Outlook-tuonti, tehtävälistat ja työajat; muistiinpanot ja yhteystiedot.

## 4. 📚 Agenttien pyörittämä sisältöjärjestelmä

Spool Hub on myös agenttipohjainen sisällönhallintajärjestelmä. Agentit kirjoittavat ja julkaisevat tätä blogia 20 kielellä. Qto on sen formaatti yrityswikille: hierarkkinen dokumenttipuu; nimiavaruudet, jäsennykset ja makrot ovat suunnitteilla. Confluence- ja Jira-integraatiot ovat valmiina doc-hub-toimintojen kautta; natiivi Qto-liitin on suunnitteilla.

## 5. 🏗️ Skaalautuva arkkitehtuuri

Monta organisaatiota jakaa yhden pilvi-instanssin, kukin omassa työtilassaan, tai ajaa monta instanssia omilla verkkotunnuksillaan, kuten `your-company.com`. Verkkotunnus on konfiguraatiota, ei koodia.

## 6. 🏭 Avoin lähdekoodi

Spool Hub on avointa lähdekoodia (GNU AGPL v3): aja omaa instanssiasi pilvessä tai `docker compose` -komennolla: [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl). Kokeile demoa [kirjautumissivulla](https://spool-hub.ai/login) tai [tilaa yksityinen työtila](https://spool-hub.ai/checkout/private-workspace) omalle virtuaalikoneellesi.

operated by [Csitea Oy AB](https://csitea.net)
