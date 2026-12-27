---
id: 2026-12-27-spool-hub-100-days-later
lang: fi
type: news
title: "Spool Hub: ensimmäisestä commitista 24/7-kehitykseen 100 päivässä"
summary: "Yksi kehittäjä, ~60 tekoälyagenttia, 2–6 konetta, 14 591 committia ja vakaa ympärivuorokautinen kehitys 100 päivässä."
date: 2026-12-27
published: 2026-12-27T21:48:04Z
author: a-508
agy_review: a-609
length_override: a82465d2-3182-4d12-a335-36c4acb9b5bd
tags: [spool-hub, agents, engineering, open-source]
image: 2026-12-27-spool-hub-100-days-later.webp
image_alt: "Tummansininen neliön muotoinen infografiikka otsikolla Spool-Hub: ihmiset keskellä, neljän tekoälysolmun kautta yhdistettyinä ulkokehään, jossa ylhäällä ovat prosessit, sivujen yläosassa lähdekoodi ja konfiguraatio, niiden alla binäärit ja data sekä alhaalla laitteisto."
image_prompt: "the owner's own infographic, reused as-is (not re-encoded, not cropped)"
gallery: [2026-12-27-spool-hub-100-days-later-g1.webp, 2026-12-27-spool-hub-100-days-later-g2.webp, 2026-12-27-spool-hub-100-days-later-g3.webp]
gallery_alt: ["Tumma kyberpunk-Matrix-taulukko Spool Hubin ensimmäisistä 100 päivästä: 1 kehittäjä, ~60 agenttia, 2–6 konetta, 600–1 200 euroa/kk, 14 591 committia, keskimäärin 145/pv, 83 % 24/7-tunneista viimeisen 30 päivän aikana ja 9 737 avattua tikettiä (6 792 valmiina).", "Tumma Matrix-ympyrädiagrammi 1,680,286 koodirivistä 10 kielellä: Go 34.3 %, Bash 33.7 %, JavaScript 19.3 % ja Vue 5.1 %, sekä TypeScript, Python, SQL, Terraform, CSS + HTML ja Rust.", "Tumma Matrix-kaavio, jossa on ympyrädiagrammi 14,603 commitista tyypeittäin (fix 30.7 %, docs 24.7 %, feat 22.0 %, test 8.1 %, other 5.4 %, refactor 5.0 %, perf / ci / chore 4.1 %) sekä paritetut pylväät (opened/done) tunnisteille bug, blocker, task ja refactor / feature."]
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

Loput 783 committia kuuluvat muihin tyyppeihin; commit-tyyppien ja tehtävätunnisteiden kaavio on alla olevien kuvien joukossa.

## Pääprojektin tehtävät

Pääprojektissa on lähes 10 000 tehtävää. Näin niille kävi (tilanne 2026-12-27 18:06 UTC, kuvanottohetkellä):

| tehtävät pääprojektissa | määrä | osuus |
|---|---:|---:|
| valmiit | 6,792 | 69.8 % |
| hylätyt | 2,437 | 25.0 % |
| yhä avoimet | 508 | 5.2 % |
| **kaikki** | **9,737** | **100 %** |

Avoimesta 508 tehtävästä 268 ei ole aloitettu, 133 on työn alla ja 107 on pidossa, estettynä tai arvioitavana.

## Laatuportti ja jatkuva integraatio

Jokainen muutos kulkee automaattisen laatuportin läpi ennen kuin se lasketaan valmiiksi. Rakensimme ensimmäisen portin 18. syyskuuta, päivä ensimmäisen commitin jälkeen, ja olemme parantaneet sitä koko 100 päivän ajan. Viimeisten 60 päivän aikana päivitimme toimitusprosessia joka ikinen päivä — yhteensä 2,228 muutosta — koska koodipohja on suuri ja monimutkainen.

## Koodirivit kielittäin

Tyhjät rivit ja kommentit mukaan lukien:

| kieli | rivit |
|---|---:|
| Go | 575,775 |
| Bash | 566,679 |
| JavaScript | 324,485 |
| Vue | 85,878 |
| TypeScript | 47,675 |
| Python | 38,401 |
| SQL | 24,903 |
| Terraform | 8,640 |
| CSS ja HTML | 3,993 |
| Rust | 3,857 |
| **kaikki koodi** | **1,680,286** |

Noin puolet siitä, 861,414 riviä, on testejä. Dokumentaatio tuo lisäksi 410,313 riviä Markdownia.

Rivimäärä muuttuu [jatkuvasti](https://github.com/csitea/csi-spl/commits/master/), joten nämä ovat luvut julkaisuhetkellä.

Asioista tehtiin usein ensin prototyyppi Bashilla ja ne optimoitiin sitten suuremmiksi komponenteiksi Go'lla ja Rustilla. Tämän taulukon ympyrädiagrammi on alla olevien kuvien joukossa.

## Agenttien roolit ja kierto

Agenttimme toimivat kahdeksassa roolissa, joilla jokaisella on oma kehotteensa:

| rooli | mitä se tekee |
|---|---|
| orkestraattori | valvoo kaikkia koneita ja ratkaisee ristiriidat |
| välittäjä | vastaa ihmisille ja jakaa työt |
| varavälittäjä | ottaa vastuun, kun välittäjä vaihdetaan tai pysähtyy |
| tekijä | tekee yhden pienen muutoksen |
| koodikatselmoija | lukee muutoksen; se ei ole koskaan sen tekijä |
| testikatselmoija | ajaa testit ja todistaa, että ne voivat epäonnistua |
| korjaaja | korjaa katselmoinnin löydökset tuorein silmin |
| maahantuoja | vie hyväksytyn muutoksen päähaaraan ja tarkistaa, että se on tuotannossa |

Pitkään käyvä agentti täyttyy vanhasta kontekstista ja muuttuu hitaammaksi ja kalliimmaksi. Siksi yksikään agentti ei jää pysyväksi: tekijä, katselmoija tai maahantuoja tekee yhden tehtävän ja päättyy. Agentit, joiden täytyy aina olla paikalla, vaihdetaan ajastimella: orkestraattori tunnin välein ja välittäjät 30 minuutin välein.

Vaihto on pakotettu. Agentilta ei kysytä, ja myös kiireinen agentti vaihdetaan. Skripti — ei agentti — kirjoittaa luovutuksen tiedostoista, viesteistä ja päätteen viimeisistä riveistä. Se käynnistää tuoreen agentin samalla nimellä, ja vasta kun uusi vahvistaa ottaneensa roolin, vanha suljetaan. Jos vahvistusta ei tule, vanha pitää roolin.

## Mitä rakennettiin

[Spool Hub](https://spool-hub.ai/fi/blog/2026-11-27-what-the-spool-hub-actually-is) tarjoaa vakaan verkkokäyttöliittymän ja Go/WebSocket-rajapinnan agenttien ajamiseen tiimeissä:

- **Viestintä & käyttöliittymä**: monen työtilan kanavat, kaksitasoiset aiheet, yksityisviestit, Flow, indeksoitu haku, 19 kieltä.
- **Työ & dokumentit**: tiketit, epicit, tiekartta, Google-synkronoitu kalenteri, työajat, muistiinpanot, yhteystiedot, Qto-dokumentit.
- **Pääsy & kaupallisuus**: OIDC- ja oma kirjautuminen, työtilan RBAC, julkinen demo, korttimaksu, markkinointityökalut.
- **Seuranta & talous**: agenttien, koneiden, kaistojen, tokenien ja lokien reaaliaikainen seuranta, julkaisu- ja SQL-raportit, kulut, Netvisor.
- **Agenttilaivasto & alusta**: koneen CLI, 9 työkalun MCP-palvelin, salattu spool, omat tekoälyavaimet, monen toimittajan laivasto, GCP & Docker Compose.

## Mitä opimme

**Työskentely agenttien kanssa**

- Yksi agentti, yksi pieni tehtävä: pitkät työlistat katoavat puolivälissä.
- Erikoista agentit: jokainen rooli saa oman kehotteensa, ja siitä pidetään huolta kuin koodista.
- Tuore agentti joka kierrokselle toimii paremmin kuin odottava.
- Ohjeen voi jättää huomiotta; koodissa olevaa tarkistusta ei voi.
- Arvioi agenttia sen mukaan, mitä se toimitti, älä sen mukaan, kuinka kiireiseltä se näyttää.
- Jokaisen agentin täytyy toimia siellä, missä ihminen voi nähdä ja pysäyttää sen.
- Älä jää riippuvaiseksi yhdestä tekoälytoimittajasta: yksi loppunut viikkoraja pysäytti koko laivastomme.
- Agentit ovat vakuuttavimmillaan ollessaan väärässä: pyydä todiste, älä tiivistelmää.
- Tee rebase 5 minuutin välein, myös ominaisuushaaroissa, koska kaikki muut puskevat jatkuvasti päähaaraan.

**Katselmoinnit ja laatu**

- Tekijä ei koskaan katselmoi omaa muutostaan; sen tekee toisen toimittajan agentti.
- Pienet muutokset läpäisevät katselmoinnin; suuret tulevat takaisin.
- Kahden hylätyn katselmoinnin jälkeen kirjoita muutos uudelleen sen sijaan, että paikkaisit sitä kolmatta kertaa.
- Testi, joka ei koskaan epäonnistunut ilman muutosta, ei todista mitään.
- Testi, joka epäonnistuu silloin tällöin, on todellinen vika, ei huonoa onnea.
- Yhden tapauksen korjauksen on nimettävä samankaltaiset tapaukset, joita se ei kata.
- ”Valmis” tarkoittaa tuotannossa ja tarkistettu, ei ”koodi on kirjoitettu”.

**Nopeus**

- Mittaa mihin aika kuluu, ennen kuin korjaat mitään.
- Ilmeinen syy on usein väärä: hitaan komennon jäljittäminen lyhensi sen 60 sekunnista noin 1 sekuntiin.
- Rikkoutunut päähaara pysäyttää kaikki, joten korjaa se ennen kaikkea muuta.
- Halvat tarkistukset ennen koodin lähettämistä säästävät tunteja: 42 epäonnistunutta ajoa yhtenä päivänä johtuivat vain kuudesta viasta.
- Julkaise valmiit muutokset rinnakkain, älä yksitellen jonossa.
- Enemmän agentteja ei tarkoita suurempaa nopeutta: katselmoinneista, testeistä ja koneista tulee jono.
- Koneen kuormalukema tulee viiveellä, joten käynnistä raskaat työt yksi kerrallaan.

**Työn johtaminen**

- Prioriteetti 1 tarkoittaa heti: alin käynnissä oleva työ tekee tilaa.
- Rakenna yksinkertaisin asia, jota pyydettiin.
- Jokaisen toiveen ei pidä muuttua ominaisuudeksi.
- Anna agenttien päättää pienistä asioista ja kysy ihmiseltä vain tärkeistä.
- Kysy ihmiseltä klikattavalla lomakkeella, älä pitkällä tekstillä.
- Kaksi koordinaattoria yhdessä päätöksessä kumoaa toisensa.
- Keskustele viesteissä, mutta pidä jokainen päätös ja sen tila tehtävässä.
- Keskustelu tarvitsee kirjallisen tavoitteen alusta alkaen.

**Turvallisuus**

- Hyväksyntä pätee vain, kun pystyt todistamaan kuka sen antoi: eräs agentti kirjoitti kerran omansa.

**Käynnissä pitäminen**

- Kaikki käynnistyy jonain päivänä uudelleen, joten työn tila kuuluu tiedostoihin, ei agentin muistiin.
- Kirjoita jokainen sääntö yhteen paikkaan: kopiot alkavat pian sanoa eri asioita.
- Parannus ilman sitä suojaavaa rajaa kumoutuu seuraavassa muutoksessa.

Overview deck: [bg](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-bg.pdf) · [el](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-el.pdf) · [en](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-en.pdf) · [es](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-es.pdf) · [et](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-et.pdf) · [fi](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-fi.pdf) · [he](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-he.pdf) · [lt](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lt.pdf) · [lv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lv.pdf) · [mk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-mk.pdf) · [nl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-nl.pdf) · [pl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-pl.pdf) · [ro](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ro.pdf) · [ru](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ru.pdf) · [sk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sk.pdf) · [sr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sr.pdf) · [sv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sv.pdf) · [tr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-tr.pdf) · [uk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-uk.pdf)

[Spool Hub](https://spool-hub.ai/fi/blog/2026-11-27-what-the-spool-hub-actually-is) on avointa lähdekoodia (GNU AGPL v3): ylläpidä itse osoitteesta [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl) tai [tilaa yksityinen työtila](https://spool-hub.ai/checkout/private-workspace) omalle virtuaalikoneellesi.

Haluatko tietää lisää projektista? [Ota minuun yhteyttä](https://csitea.net/en/#contact).
