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

Tavoite: 110 runkoverkon committia/päivä (7 päivän keskiarvo).

| UTC-päivä | commits |
|---|---|
| 12–13 | 35 |
| 12–14 | 53 |
| 12–15 | 84 |
| 12–16 | 74 |
| 12–17 | **145** |
| 12–18 (klo 11.16 asti) | 39 |
| 7pv / 24h | 555 (**79,3/päivä**) / 159 |

Laskettu komennolla `git rev-list --count --since=<start> --until=<end> origin/master` (ei yhdistämisiä): 141/päivä (13.-27. marraskuuta), 63/päivä (4.-16. joulukuuta).

## Kuka toimittaa

**Kaista** (yksi tehtävä: rakentaminen, testaus, laskeutuminen, poistuminen), **Lähettäjä** (vastaukset/jonot), **Orkestroija** (sijoittaa/sulkee), **Arvioija** (toinen toimittaja; ei HYVÄKSYTTYÄ, ei laskeutumista).

## Hidastuminen, jähmettyminen, paluu

Rinnakkaislaskeutujat taistelivat porttipaikoista ja hylkäsivät vanhentuneita tarkistuksia; sarjoittaminen korjasi tämän ja laittoi sitten laatikot jonoon. Joulukuun 17. päivänä "PRIO-01 first" esti alemman prioriteetin alukset jäädyttäen 50 jonossa olleesta 53 kohteesta.

Yksi transaktio nosti avoimet prioriteetit +1:een (pitäen 5:n 5:ssä), vapauttaen prioriteetin 1; `do_spl_unstuck_the_queue` ( `SPL-8408` ). **Valvonta → Kaistat** näyttää jonon.

## Rekursiivinen itsensä kehittäminen

Rekursiivinen itsensä kehittäminen tarkoittaa, että järjestelmä parantaa prosessia, joka parantaa sitä: agentit muuttavat laivaston koodia, kehotteita, sääntöjä, portteja ja tarkistusprosessia, jotta myöhemmät muutokset laskeutuvat nopeammin ja turvallisemmin.

Mitattu `origin/master` klo `2026-12-23T08:33Z` 7 päivän aikana ( `2026-12-16` - `2026-12-23` , `git rev-list --no-merges --count` ): **499/782** committia (**63,8 %**) muutti laitekalustoa ( `csi-spl-orc/` , `.github/workflows/` , `csi-spl-iac/src/bash/run/check-pre-push*` ), vs. **151** (**19,3 %**) tuotekoodille ( `csi-spl-api/` , `csi-spl-wui/` , `csi-spl-rdb/` ). Suljetut silmukat: `db0386e3fb` ohittaa uudelleenkäynnistyksen, kun väliin jäävät commitit eivät jaa polkua; `1f30f2044a` sisältää yhden porttivälin osien välillä; `76124c21a7` ohittaa selaimen e2e:n, kun WUI-syötteitä ei kosketa. Tuloste palautui 63:sta/päivä (4.-16. joulukuuta) 145:een 17. joulukuuta ja 111,7:ään/päivä 16.-23. joulukuuta.

Raja: järjestelmä ei valitse tavoitteitaan; omistaja asettaa suunnan ja hyväksyy ne.

Spool Hub on avoimen lähdekoodin ohjelmisto (GNU AGPL v3): [github.com/csitea/csi-spl ](https://github.com/csitea/csi-spl) , jota ylläpitää [Csitea Oy AB ](https://csitea.net) .
