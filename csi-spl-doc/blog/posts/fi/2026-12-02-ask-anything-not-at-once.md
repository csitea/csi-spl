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
## Mittaa ensin

Tavoite: 110 commits päivässä (7 päivän keskiarvo).

| UTC päivä | commits |
|---|---|
| 12-13 | 35 |
| 12-14 | 53 |
| 12-15 | 84 |
| 12-16 | 74 |
| 12-17 | **145** |
| 12–18 (klo 11.16 asti) | 39 |
| 7pv / 24h | 555 (**79,3/päivä**) / 159 |

Laskettu komennolla `git rev-list --count --since=<start> --until=<end> origin/master` (ei yhdistämisiä): 141/päivä (13.-27. marraskuuta), 63/päivä (4.-16. joulukuuta).

## Kuka toimittaa

**Kaista**(yksi tehtävä: rakentaminen, testaus, laskeutuminen, poistuminen),**Lähettäjä**(vastaukset/jonot),**Orkestroija**(sijoittaa/sulkee),**Arvioija** (toinen toimittaja; ei PASS eikä laskeutumista).

## Hidastuminen, jähmettyminen, paluu

Rinnakkaislaskeutujat taistelivat porttipaikoista ja pudottivat vanhentuneita shekkejä; sarjoittaminen korjasi tämän ja laittoi sitten laatikot jonoon. " PRIO-01 ensin" laskeutui 17. joulukuuta; seuraavana aamuna kaksi estettyä prioriteetin 1 kohdetta jäätyi jonossa 50/53.

Joulukuun 18. päivänä yksi tapahtuma nosti prioriteetteja +1 (5 pysyi 5:ssä), vapauttaen prioriteetin 1; `do_spl_unstuck_the_queue` ( SPL-8403 ) automatisoi tämän. Joulukuun 17. päivästä lähtien laatikot ovat vuorotellen saaneet vapaata CPU/RAM ja 5 minuutin uudelleenjärjestyksiä (145 commits 17. joulukuuta). Suuret muutokset (>300 riviä tai P1 ) jakoivat tarkastelun ja testit (`SPL-8408`). **Seuranta → Kaistat** osoittaa sen.

## Rekursiivinen itsensä kehittäminen

Rekursiivinen itsensä kehittäminen tarkoittaa itseään parantavan prosessin parantamista: agentit päivittävät kalustokoodia, kehotteita, sääntöjä, portteja ja arviointeja, jotta tulevat muutokset tapahtuvat nopeammin ja turvallisemmin.

Mitattu `origin/master` kutsulla (`2026-12-23T08:33Z`, 7 päivää `12-16` – `12-23`, `git rev-list --no-merges --count`): **499/782** commits (**63,8 %**) muutetusta laitekannasta (`csi-spl-orc/`, `.github/workflows/`, `csi-spl-iac/src/bash/run/check-pre-push*`), vs. **151** (**19,3 %**) tuotekoodia (`csi-spl-api/`, `csi-spl-wui/`, `csi-spl-rdb/`).

Suljetut silmukat:
- `db0386e3fb` ohittaa uudelleentahdistuksen erillisillä pääliikkeillä (6 hylkäystä, ~45 min kukin, n=1 ; jälkeen: ei vielä mitattu).
- `1f30f2044a` pitää sisällään yhden porttiaukon osien poikki (37/141 odotettua ajoa, 11,3 h/24 h; jälkeen: ei vielä mitattu).
- `76124c21a7` ohittaa selaimen e2e ilman WUI muutoksia (4/12 8-shard suoritetaan 60 puskussa, 678,2 juoksijaa minuutissa; 4 uudelleenpelatun alueen jälkeen suunnitelma 1 shard).

Tuotanto elpyi 63:sta päivässä (4.–16. joulukuuta) 145:een (17. joulukuuta) ja 111,7:ään päivässä (16.–23. joulukuuta).

Raja: omistaja asettaa tavoitteita ja hyväksyy ne.

Spool Hub on avoimen lähdekoodin ohjelmisto ( GNU AGPL v3 ): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl), jota ylläpitää [Csitea Oy AB](https://csitea.net).
