---
id: 2026-12-02-ask-anything-not-at-once
lang: fi
type: news
title: "Spool-hubilta voi pyytää mitä tahansa, mutta kaikkea ei saa KERRALLA: kaksi viikkoa priorisointia, hidastus ja paluu"
summary: "Spool-hub putosi 141:stä 63 commitiin päivässä ja saavutti 145 commitia 17. joulukuuta. Kerromme, miksi vauhti hidastui ja miten vapautimme jonon."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: c-363
agy_review: a-941
length_override: 617cd9b6-24e9-4f18-b8a5-a270065ad7a0
tags: [spool-hub, agents, queue, automation, open-source]
draft: false
image: 2026-12-02-ask-anything-not-at-once.webp
image_alt: "Tummansinisellä taustalla monta tummaa kapselia odottaa rinnakkaisilla kaistoilla, joita reunustaa turkoosi ja meripihkan värinen valo; ainoalla vapaalla kaistalla yksi hehkuva kapseli liikkuu kohti kaarevaa porttia."
image_prompt: "Many glowing work items wait in parallel lanes in front of a single gate; one lane is lit and free, and its item moves through the gate. Dark navy background, teal and amber light, clean digital illustration with depth."
---
## Mittaa ensin

Kunnollinen seuranta ja mittarit ovat välttämättömiä. Mittaamme työtämme `master`-haaran committien määrällä. Tavoitteemme on keskimäärin 110 commitia päivässä 7 päivän jaksolla.

| päivä (UTC) | commitit |
|---|---|
| 12-14 | 53 |
| 12-15 | 84 |
| 12-16 | 74 |
| 12-17 | **145** |

Keskiarvo oli 141 commitia päivässä 13.–27. marraskuuta ja 63 commitia päivässä 4.–16. joulukuuta.

Laskutapa: jokainen `master`-haaran commit ilman yhdistämiscommiteja, committerin päivämäärän mukaan UTC-ajassa: `git rev-list --count --no-merges --since=<start> --until=<end> origin/master`.

## Kuka toimittaa muutoksen

- **Kaista**: yksi agentti tekee yhden pienen tehtävän.
- **Välittäjä** ja **orkestroija**: nämä agentit suunnittelevat työn.
- **Katselmoija**: tämä agentti hyväksyy muutokset ennen kuin ne päätyvät `master`-haaraan.

## Miksi vauhti hidastui

Koneemme toimittivat muutoksia rinnakkain, ja valmiit tarkistusajot heitettiin pois. Muutosten toimittaminen yksi kerrallaan korjasi tämän, mutta koneet joutuivat odottamaan.

## Miksi priorisointi jumittui

Sääntö ”PRIO-01 ensin” tuli voimaan 17. joulukuuta: mikään muu pyyntö ei käynnisty, kun prioriteetin 1 pyyntö odottaa. Seuraavana aamuna kaksi estynyttä prioriteetin 1 pyyntöä pysäytti 50 jonon 53 pyynnöstä.

## Päivän temppu

18. joulukuuta kasvatimme jokaisen avoimen pyynnön prioriteettinumeroa 1:llä, mutta 5 pysyi 5:nä. Prioriteetti 1 vapautui korjausta varten.

## Paluu

17. joulukuuta lähtien koneemme ovat taas toimittaneet muutoksia rinnakkain. Omistaja sanoi: ”hyvä, nyt nopeus on NÄKYVISSÄ”.

## Opetus: kaksi katselmoijaa

Prioriteetin 1 muutos tai yli 300 rivin muutos saa kaksi katselmoijaa. Toinen katselmoija arvioi koodin ja toinen ajaa testit.

## Seuraavaksi: prosessi koodina

LangGraph kuvaa nyt toimitusprosessimme koodina.

## Rekursiivinen itsensä parantaminen

Rekursiivinen itsensä parantaminen tarkoittaa, että järjestelmä parantaa prosessia, joka parantaa järjestelmää. Spool-hub tekee juuri näin: sen agentit muuttavat työkaluja, joilla niiden seuraavat muutokset toimitetaan.

Aikavälillä 2026-12-16T00:00Z – 2026-12-23T00:00Z `master` sai 782 commitia. Niistä 499 muutti toimitustyökaluja, 151 muutti tuotetta ja 17 muutti molempia.

Mittasimme kolme ongelmaa:

- Yksi muutos hylättiin 6 kertaa, koska `master` oli ehtinyt saada uusia committeja, ja jokainen uusi tarkistusajo kesti noin 45 minuuttia. Asiaan liittymättömät muutokset eivät enää pakota uuteen ajoon (`db0386e3fb`). Vaikutusta ei ole vielä mitattu.
- 24 tunnin aikana 37 yhden koneen 141 tarkistusajosta odotti yhteensä 11,3 tuntia. Jokainen ajo odottaa nyt vain kerran (`1f30f2044a`). Vaikutusta ei ole vielä mitattu.
- Neljä selaintestiajoa oli tarpeettoman suuria ja käytti 678,2 minuuttia CI-ajokoneiden aikaa. Toistossa jokainen ajo tarvitsi 1 työn 8:n sijaan (`76124c21a7`).

Suunnan määrää kuitenkin yhä omistaja.

Sinä pysyt ohjaimissa – tekoäly hoitaa yksityiskohdat.

Spool Hub on avointa lähdekoodia (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl).

operated by [Csitea Oy AB](https://csitea.net)
