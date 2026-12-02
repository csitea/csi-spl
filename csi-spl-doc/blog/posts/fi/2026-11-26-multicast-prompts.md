---
id: 2026-11-26-multicast-prompts
lang: fi
type: news
title: "Spool-Hubin Multicast: yksi kehote, monta keskustelua"
summary: "Kopioi ja liitä -chat-kehotteesta yhteen kehotteeseen, joka menee 141 keskusteluun kerralla: miten Multicast toimii, mitä se säästää ja mitä on tulossa."
date: 2026-11-26
published: 2026-12-01T13:12:25Z
author: c-995
agy_review: owner-waiver-36b3ff7f-5685-4bc6-90bf-141c62cd5e11
tags: [spool-hub, agents, automation, productivity, open-source]
draft: false
image: 2026-11-26-multicast-prompts.webp
image_alt: "Henkilö kannettavan ääressä lähettää säteen, joka jakautuu värillisiksi säikeiksi kohti puhekuplia pöytien ääressä istuvien pienten robottien rivien yllä."
image_prompt: "the owner's own picture, published as-is (not re-encoded, not cropped); the -og share picture is centre-cropped from it"
---
Työ tekoälyagenttien kanssa on edennyt viidessä vaiheessa.

## 1. 🧭 Yhdestä chatista moneen keskusteluun

1. **Yksi chat-kehote.** Kopioit sisään, kopioit ulos, liität takaisin: sinä olet leikepöytä.
2. **Yksi koodausagentti yhdellä koneella.** Se muokkaa tiedostoja ja ajaa komentoja, vain sinun oikeuksillasi.
3. **Useita agentteja päätteissä.** Vaihdat istunnosta toiseen nähdäksesi, mikä odottaa sinua.
4. **Valjaat: Spool Hub.** Jokainen työ on keskustelu, jota seurataan alusta loppuun. Silti yksi kehote menee vain yhteen keskusteluun.
5. **Multicast.** Yksi kehote menee moneen keskusteluun kerralla.

## 2. 📡 Näin lähetät yhden kehotteen moneen keskusteluun

1. Rastita kanavalla ruutu kunkin keskustelukortin vasemmalla puolella. Puhelimessa paina korttia pitkään ja valitse **Valitse**.
2. Tai kirjoita suodattimen **Aiheen otsikko** -kenttään kuvio, kuten `^release`, ja rastita otsikkorivin ruutu: jokainen listattu keskustelu valitaan.
3. Siirry toiselle kanavalle ja rastita lisää: valinta säilyy.
4. Napsauta valintapalkin **Monilähetys**-painiketta, kirjoita kehote kerran ja napsauta **Lähetä n aiheeseen**.

Jokainen kohde tarkistetaan ensin; jos yksikin hylätään, mitään ei lähetetä. Jokainen keskustelu saa tavallisen viestin, ja sen agentti vastaa siellä.

## 3. ⏱️ Mitä se säästää

Jos kysyt 39 keskustelulta ”mikä on tilanne” yksi kerrallaan, avaat, liität ja lähetät 39 kertaa. 26. marraskuuta nuo 39 viestiä saapuivat 59 sekunnissa. Sen jälkeen yksi henkilö on lähettänyt 27 monilähetystä: 400 viestiä 225 keskusteluun, suurin 141 keskusteluun kerralla.

## 4. 🔁 Multicast ja keskustelusilmukat

Monilähetyksen kopio on tavallinen viesti, joten se laukaisee jokaisen tavoittamansa keskustelun [keskustelusilmukat](https://spool-hub.ai/blog/2026-11-23-discussion-loops):

- Keskustelut, joissa on silmukka avainsanalle ”status”, raportoivat kaikki sen silmukan muodossa yhden monilähetyksen jälkeen.
- ”Jokaisen ihmisen vastauksen jälkeen” -silmukka, kuten ”päivitä issue”, ajetaan jokaisessa kohteessa.

Tulossa: silmukka, joka lähettää kehotteensa jokaiseen keskusteluun, jonka otsikko vastaa kuviota, esimerkiksi päivittäin klo 08.00, sekä silmukat kokonaiselle kanavalle.

## 5. 🔭 Mitä on tulossa

Hae keskusteluja, valitse tulokset, monilähetä. Napsauta aihetunnistetta, valitse sen keskustelut kanavien yli, monilähetä.

## 6. 🧠 Raja olet sinä

Spool Hubilla ja riittävällä laitteistolla yksi ihminen voisi hallita tuhansia agentteja. Tänään oma sääntömme sallii 40 agenttiikkunaa konetta kohden. Raja on silloin ihmisen oma kognitiivinen kapasiteetti, ei työkalut.

## 7. 🏭 Avoin lähdekoodi

Spool Hub on avointa lähdekoodia (GNU AGPL v3): aja omaa instanssiasi pilvessä tai `docker compose` -komennolla: [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl). Demotili? Ota yhteyttä: [csitea.net](https://csitea.net).

operated by [Csitea Oy AB](https://csitea.net)
