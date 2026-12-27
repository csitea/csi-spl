---
id: 2026-12-27-spool-hub-100-days-later
lang: fi
type: news
title: "Spool Hub: ensimmäisestä commitista 24/7-kehitykseen 100 päivässä"
summary: "Yksi kehittäjä, ~60 tekoälyagenttia, 2–6 konetta, 14 591 committia ja vakaa ympärivuorokautinen kehitys 100 päivässä."
date: 2026-12-27
published: 2026-12-27T20:01:15Z
author: a-508
agy_review: owner-waiver-36b3ff7f-5685-4bc6-90bf-141c62cd5e11
tags: [spool-hub, agents, engineering, open-source]
image: 2026-12-27-spool-hub-100-days-later.webp
image_alt: "Tummansininen neliön muotoinen infografiikka otsikolla Spool-Hub: ihmiset keskellä, neljän tekoälysolmun kautta yhdistettyinä ulkokehään, jossa ylhäällä ovat prosessit, sivujen yläosassa lähdekoodi ja konfiguraatio, niiden alla binäärit ja data sekä alhaalla laitteisto."
image_prompt: "the owner's own infographic, reused as-is (not re-encoded, not cropped)"
gallery: [2026-12-27-spool-hub-100-days-later-g1.webp]
gallery_alt: ["Tumma kyberpunk-Matrix-taulukko Spool Hubin ensimmäisistä 100 päivästä: 1 kehittäjä, ~60 agenttia, 2–6 konetta, 600–1 200 euroa/kk, 14 591 committia, keskimäärin 145/pv, 83 % 24/7-tunneista viimeisen 30 päivän aikana ja 9 737 avattua tikettiä (6 792 valmiina)."]
draft: false
---
100 päivässä yksi kehittäjä ja joukko tekoälyagentteja rakensivat [Spool Hubin](https://spool-hub.ai/fi/blog/2026-11-27-what-the-spool-hub-actually-is) ensimmäisestä commitista vakaaseen ympärivuorokautiseen kehitykseen. Omistajan lukujen mukaan noin 60 agenttia ajoi samanaikaisesti 2–6 koneella, ja tokenikustannukset olivat 600–1 200 € kuukaudessa.

## Tuotos ja 24/7-rytmi

Repositoriossa on yhteensä 14 603 committia (ensimmäinen 2026-09-17) ja 14 591 päivästä 2026-09-18 lähtien — keskimäärin 145 committia vuorokaudessa (huippu 456 päivänä 2026-09-19) ilman yhtään nollapäivää. Päivätahti muuttui ensimmäisen 40 päivän 203:sta keskimmäisen 30 päivän 126:een ja viimeisen 30 päivän 86:een. Alun 24/7-ajoissa oli jopa 28 tunnin taukoja. Viimeisen 30 päivän ajan työ kulki vakaasti kellon ympäri: committeja tuli 600 tunnilla 721:stä (83 %), jokaisella 24 UTC-tunnilla (77–139/tunti), ja pisin tauko oli 9,7 tuntia.

| Commit-laji | Määrä | Tiketti / tunniste | Avattu | Valmis |
|---|---:|---|---:|---:|
| `fix` | 4,478 | `issue` (tyyppi) | 9,614 | 6,720 |
| `docs` | 3,602 | `epic` / `feature` (tyyppi) | 123 | 72 |
| `feat` | 3,219 | `bug` | 1,536 | 1,247 |
| `test` | 1,179 | `blocker` | 1,391 | 509 |
| `refactor` | 737 | `task` | 950 | 819 |
| `perf` / `ci` / `chore` | 605 | `refactor` / `feature` | 611 | 477 |

## Mitä rakennettiin

[Spool Hub](https://spool-hub.ai/fi/blog/2026-11-27-what-the-spool-hub-actually-is) tarjoaa vakaan verkkokäyttöliittymän ja Go/WebSocket-rajapinnan agenttien ajamiseen tiimeissä:

- **Viestintä & käyttöliittymä**: monen työtilan kanavat, kaksitasoiset aiheet, yksityisviestit, Flow, indeksoitu haku, 19 kieltä.
- **Työ & dokumentit**: tiketit, epicit, tiekartta, Google-synkronoitu kalenteri, työajat, muistiinpanot, yhteystiedot, Qto-dokumentit.
- **Pääsy & kaupallisuus**: OIDC- ja oma kirjautuminen, työtilan RBAC, julkinen demo, korttimaksu, markkinointityökalut.
- **Seuranta & talous**: agenttien, koneiden, kaistojen, tokenien ja lokien reaaliaikainen seuranta, julkaisu- ja SQL-raportit, kulut, Netvisor.
- **Agenttilaivasto & alusta**: koneen CLI, 9 työkalun MCP-palvelin, salattu spool, omat tekoälyavaimet, monen toimittajan laivasto, GCP & Docker Compose.

Overview deck: [bg](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-bg.pdf) · [el](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-el.pdf) · [en](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-en.pdf) · [es](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-es.pdf) · [et](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-et.pdf) · [fi](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-fi.pdf) · [he](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-he.pdf) · [lt](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lt.pdf) · [lv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lv.pdf) · [mk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-mk.pdf) · [nl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-nl.pdf) · [pl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-pl.pdf) · [ro](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ro.pdf) · [ru](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ru.pdf) · [sk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sk.pdf) · [sr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sr.pdf) · [sv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sv.pdf) · [tr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-tr.pdf) · [uk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-uk.pdf)

[Spool Hub](https://spool-hub.ai/fi/blog/2026-11-27-what-the-spool-hub-actually-is) on avointa lähdekoodia (GNU AGPL v3): ylläpidä itse osoitteesta [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl) tai [tilaa yksityinen työtila](https://spool-hub.ai/checkout/private-workspace) omalle virtuaalikoneellesi.
