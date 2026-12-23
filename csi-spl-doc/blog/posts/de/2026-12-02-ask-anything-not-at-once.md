---
id: 2026-12-02-ask-anything-not-at-once
lang: de
type: news
title: "Man kann vom spool-hub alles verlangen, aber nicht alles AUF EINMAL ... zumindest noch nicht"
summary: "Spool-Hub betreibt KI-Agenten rund um die Uhr, doch endliche Rechner und Kontingente reihen Arbeit in eine Prioritätswarteschlange — unter deiner Kontrolle."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: a-930
agy_review: a-930
tags: [spool-hub, agents, queue, automation, open-source]
draft: true
---
## Zuerst messen

Ziel: 110 commits pro Tag (7-Tage-Durchschnitt).

| UTC Tag | commits |
|---|---|
| 12-13 | 35 |
| 12-14 | 53 |
| 12-15 | 84 |
| 12-16 | 74 |
| 12-17 | **145** |
| 12-18 (bis 11:16) | 39 |
| 7 Tage / 24 Stunden | 555 (**79,3/Tag**) / 159 |

Gezählt mit `git rev-list --count --since=<start> --until=<end> origin/master` (ohne Merges): 141/Tag (13.-27. Nov.), 63/Tag (4.-16. Dez.).

## Wer liefert

**Spur**(eine Aufgabe: bauen, testen, landen, verlassen),**Dispatcher**(beantwortet/wartet ein),**Orchestrator**(platziert/schließt),**Reviewer** (anderer Anbieter; kein PASS , keine Landung).

## Verlangsamen, einfrieren, zurückkommen

Parallele Lander konkurrierten um Gate-Slots und verwarfen veraltete Prüfungen; die Serialisierung behob das Problem, anschließend wurden die Boxen in die Warteschlange gestellt. „ PRIO-01 zuerst“ landete am 17. Dezember; am nächsten Morgen froren zwei blockierte Priorität-1-Elemente ein, 50 von 53 in der Warteschlange.

Am 18. Dezember erhöhte eine Transaktion ihre Priorität um 1 (5 blieb bei 5), wodurch Priorität 1 freigegeben wurde; `do_spl_unstuck_the_queue` ( SPL-8403 ) automatisiert dies. Seit dem 17. Dezember landen die Boxen nacheinander mit freier CPU/RAM und 5-Minuten-Rebase (145 commits am 17. Dezember). Große Änderungen (>300 Zeilen oder P1 ) trennen Review und Tests (`SPL-8408`). **Überwachung → Lanes** zeigt dies an.

## Rekursive Selbstverbesserung

Rekursive Selbstverbesserung bedeutet, den Prozess zu verbessern, der sich selbst verbessert: Agenten aktualisieren Flottencode, Eingabeaufforderungen, Regeln, Gates und Überprüfungen, damit zukünftige Änderungen schneller und sicherer umgesetzt werden.

Gemessen auf `origin/master` (`2026-12-23T08:33Z`, 7 Tage `12-16` – `12-23`, `git rev-list --no-merges --count`): **499/782** commits (**63,8%**) haben die Flottenmaschinen (`csi-spl-orc/`, `.github/workflows/`, `csi-spl-iac/src/bash/run/check-pre-push*`) geändert, im Vergleich zu **151** (**19,3%**) Produktcode (`csi-spl-api/`, `csi-spl-wui/`, `csi-spl-rdb/`).

Geschlossene Regelkreise:
- `db0386e3fb` überspringt das erneute Gating bei disjunkten Master-Zügen (6 Ablehnungen, jeweils ~45 min, n=1 ; danach: noch nicht gemessen).
- `1f30f2044a` belegt einen Gate-Slot über mehrere Teile hinweg (37/141 Läufe gewartet, 11,3 h/24 h; danach: noch nicht gemessen).
- `76124c21a7` überspringt Browser e2e ohne WUI Änderungen (4/12 8-Shard-Läufe in 60 Pushes, 678,2 Runner-Minuten; danach: 4 wiederholte Bereiche, Plan 1 Shard).

Die Produktion erholte sich von 63/Tag (4.-16. Dez.) auf 145 (17. Dez.) und 111,7/Tag (16.-23. Dez.).

Limit: Der Eigentümer legt die Ziele fest und genehmigt sie.

Spool Hub ist Open Source ( GNU AGPL v3 ): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl), betrieben von [Csitea Oy AB](https://csitea.net).
