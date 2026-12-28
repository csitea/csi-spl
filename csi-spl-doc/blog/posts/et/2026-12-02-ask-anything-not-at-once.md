---
id: 2026-12-02-ask-anything-not-at-once
lang: et
type: news
title: "spool-hubilt võib küsida kõike, aga kõike KORRAGA ei saa: kaks nädalat triaaži, aeglustumine ja tagasitulek"
summary: "spool-hub langes 141-lt 63 commitile päevas ja jõudis 17. detsembril 145-ni. Selgitame aeglustumist ja seda, kuidas järjekorra vabastasime."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: c-363
agy_review: a-941
length_override: 617cd9b6-24e9-4f18-b8a5-a270065ad7a0
tags: [spool-hub, agents, queue, automation, open-source]
draft: false
image: 2026-12-02-ask-anything-not-at-once.webp
image_alt: "Tumesinisel taustal ootavad paljud tumedad kapslid paralleelsetel radadel, mida ääristab türkiissinine ja merevaigukollane valgus; ainsal vabal rajal liigub üks helendav kapsel kaarja värava poole."
image_prompt: "Many glowing work items wait in parallel lanes in front of a single gate; one lane is lit and free, and its item moves through the gate. Dark navy background, teal and amber light, clean digital illustration with depth."
---
## Kõigepealt mõõdame

Korralik seire ja mõõdikud on hädavajalikud. Mõõdame oma tööd `master`-haru commitide arvuga. Meie eesmärk on keskmiselt 110 commitit päevas 7 päeva jooksul.

| päev (UTC) | commitid |
|---|---|
| 12-14 | 53 |
| 12-15 | 84 |
| 12-16 | 74 |
| 12-17 | **145** |

Keskmine oli 13.–27. novembrini 141 commitit päevas ja 4.–16. detsembrini 63 commitit päevas.

Kuidas me loeme: iga commit `master`-harus ilma mergedeta, committeri kuupäeva järgi UTC-s: `git rev-list --count --no-merges --since=<start> --until=<end> origin/master`.

## Kes muudatuse kohale toimetab

- **Rada**: üks agent teeb ühe väikese ülesande.
- **Dispetšer** ja **orkestreerija**: need agendid planeerivad tööd.
- **Ülevaataja**: see agent kinnitab muudatused enne, kui need jõuavad `master`-harusse.

## Miks töö aeglustus

Meie masinad toimetasid muudatusi kohale paralleelselt ja lõpetatud kontrollkäivitused visati minema. Ühe muudatuse korraga kohale toimetamine lahendas selle, aga masinad ootasid.

## Miks triaaž kinni jäi

Reegel „PRIO-01 kõigepealt“ tuli 17. detsembril: ükski teine päring ei alga, kui ootel on prioriteediga 1 päring. Järgmisel hommikul külmutasid kaks blokeeritud prioriteediga 1 päringut 50 päringut järjekorra 53-st.

## Tänane nipp

18. detsembril suurendasime iga avatud päringu prioriteedinumbrit 1 võrra, kuid 5 jäi 5-ks. Prioriteet 1 jäi parandusele vabaks.

## Tagasitulek

Alates 17. detsembrist toimetavad meie masinad muudatusi jälle paralleelselt kohale. Omanik ütles: „hea, nüüd on kiirus NÄHTAV“.

## Õppetund: kaks ülevaatajat

Prioriteediga 1 muudatus või üle 300 rea pikkune muudatus saab kaks ülevaatajat. Üks hindab koodi ja teine käivitab testid.

## Järgmiseks: töövoog koodina

LangGraph kirjeldab nüüd meie tarneprotsessi koodina.

## Rekursiivne enesetäiustamine

Rekursiivne enesetäiustamine tähendab, et süsteem täiustab protsessi, mis süsteemi ennast täiustab. spool-hub teeb just seda: selle agendid muudavad tööriistu, mis nende järgmised muudatused kohale toimetavad.

Ajavahemikus 2026-12-16T00:00Z kuni 2026-12-23T00:00Z sai `master` 782 commitit. Neist 499 muutsid tarnetööriistu, 151 muutsid toodet ja 17 muutsid mõlemat.

Mõõtsime kolme probleemi:

- Üks muudatus lükati 6 korda tagasi, sest `master` oli vahepeal edasi liikunud, ja iga uus kontrollkäivitus võttis umbes 45 minutit. Asjasse mittepuutuvad muudatused ei nõua enam uut käivitust (`db0386e3fb`). Mõju pole veel mõõdetud.
- 24 tunni jooksul ootasid 37 kontrollkäivitust 141-st ühel masinal kokku 11,3 tundi. Nüüd ootab iga käivitus ainult ühe korra (`1f30f2044a`). Mõju pole veel mõõdetud.
- Neli brauseritestide käivitust olid vajalikust suuremad ja kulutasid 678,2 minutit CI runnerite aega. Kordusel vajas iga käivitus 8 töö asemel 1 tööd (`76124c21a7`).

Suuna määrab aga endiselt omanik.

Kontroll jääb sinule - tehisintellekt hoolitseb üksikasjade eest.

Spool Hub on avatud lähtekoodiga (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl).

operated by [Csitea Oy AB](https://csitea.net)
