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

Ziel: 110 Trunk-Commits pro Tag (7-Tage-Durchschnitt).

| UTC-Tag | Commits |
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

**Spur** (eine Aufgabe: bauen, testen, landen, verlassen), **Dispatcher** (beantwortet/wartet ein), **Orchestrator** (platziert/schließt), **Reviewer** (anderer Anbieter; kein PASS, keine Landung).

## Verlangsamen, einfrieren, zurückkommen

Parallele Lander konkurrierten um Gate-Slots und verwarfen veraltete Prüfungen; die Serialisierung behob das Problem und reiht die Boxen anschließend in die Warteschlange ein. Am 17. Dezember blockierte „PRIO-01 first“ niedrigere Prioritäten und fror 50 von 53 in der Warteschlange befindlichen Elementen ein.

Eine Transaktion erhöhte die Priorität offener Prozesse um 1 (Priorität 5 blieb unverändert), wodurch Priorität 1 freigegeben wurde; `do_spl_unstuck_the_queue` (SPL-8403) automatisiert diesen Vorgang. Die Prozesse werden nun der Reihe nach verarbeitet, benötigen freie CPU/RAM und führen alle 5 Minuten einen Rebase durch – am 17. Dezember wurden 145 Commits erreicht. Größere Änderungen (>300 Zeilen oder P1) werden in Code-Review und Tests aufgeteilt ( `SPL-8408` ). Die Warteschlange wird unter **Überwachung → Lanes** angezeigt.

## Rekursive Selbstverbesserung

Rekursive Selbstverbesserung bedeutet, dass ein System den Prozess verbessert, der es selbst verbessert: Agenten ändern den Code der Flotte, die Eingabeaufforderungen, die Regeln, die Kontrollmechanismen und den Überprüfungsprozess, damit spätere Änderungen schneller und sicherer umgesetzt werden.

Gemessen auf `origin/master` am `2026-12-23T08:33Z` über 7 Tage ( `2026-12-16` bis `2026-12-23` , `git rev-list --no-merges --count` ): **499 von 782** Commits (**63,8 %**) betrafen die Fleet-Engineering-Komponenten ( `csi-spl-orc/` , `.github/workflows/` , `csi-spl-iac/src/bash/run/check-pre-push*` ), im Vergleich zu **151** (**19,3 %**) für den Produktcode ( `csi-spl-api/` , `csi-spl-wui/` , `csi-spl-rdb/` ). Geschlossene Schleifen: `db0386e3fb` überspringt das erneute Gating, wenn zwischengeschaltete Commits keinen gemeinsamen Pfad haben. `1f30f2044a` belegt einen Gate-Slot über mehrere Teile hinweg; `76124c21a7` überspringt die Browser-Ende-zu-Ende-Prüfung, wenn die WUI-Eingaben unverändert sind. Die Ausgabe erholte sich von 63/Tag (4.–16. Dez.) auf 145 am 17. Dez. und 111,7/Tag vom 16.–23. Dez.

Einschränkung: Das System wählt seine Ziele nicht selbst; der Eigentümer gibt die Richtung vor und genehmigt sie.

Spool Hub ist Open Source (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl ](https://github.com/csitea/csi-spl) , betrieben von [Csitea Oy AB ](https://csitea.net) .
