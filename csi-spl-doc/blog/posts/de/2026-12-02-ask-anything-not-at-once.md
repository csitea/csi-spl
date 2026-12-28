---
id: 2026-12-02-ask-anything-not-at-once
lang: de
type: news
title: "Man kann vom spool-hub alles verlangen, aber nicht alles AUF EINMAL: zwei Wochen Triage, ein Einbruch und ein Comeback"
summary: "Der spool-hub fiel von 141 auf 63 Commits pro Tag und erreichte am 17. Dezember 145. Hier erklären wir den Einbruch und wie wir die Warteschlange befreit haben."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: c-363
agy_review: a-941
length_override: 617cd9b6-24e9-4f18-b8a5-a270065ad7a0
tags: [spool-hub, agents, queue, automation, open-source]
draft: false
image: 2026-12-02-ask-anything-not-at-once.webp
image_alt: "Vor dunklem Marineblau warten viele dunkle Kapseln in parallelen Bahnen, gesäumt von türkisem und bernsteinfarbenem Licht; in der einzigen freien Bahn bewegt sich eine leuchtende Kapsel auf ein gewölbtes Tor zu."
image_prompt: "Many glowing work items wait in parallel lanes in front of a single gate; one lane is lit and free, and its item moves through the gate. Dark navy background, teal and amber light, clean digital illustration with depth."
---
## Zuerst messen

Gutes Monitoring und Kennzahlen sind Pflicht. Wir messen unsere Arbeit an der Zahl der Commits auf `master`. Unser Ziel ist ein Durchschnitt von 110 Commits pro Tag über 7 Tage.

| Tag (UTC) | Commits |
|---|---|
| 12-14 | 53 |
| 12-15 | 84 |
| 12-16 | 74 |
| 12-17 | **145** |

Vom 13. bis 27. November lag der Durchschnitt bei 141 Commits pro Tag, vom 4. bis 16. Dezember bei 63 Commits pro Tag.

So zählen wir: jeder Commit auf `master` ohne Merges, nach Committer-Datum in UTC: `git rev-list --count --no-merges --since=<start> --until=<end> origin/master`.

## Wer eine Änderung ausliefert

- **Lane**: Ein Agent erledigt eine kleine Aufgabe.
- **Dispatcher** und **Orchestrator**: Diese Agenten planen die Arbeit.
- **Reviewer**: Dieser Agent gibt Änderungen frei, bevor sie `master` erreichen.

## Warum es langsamer wurde

Unsere Maschinen lieferten Änderungen parallel aus, und fertige Prüfläufe wurden verworfen. Eine Änderung nach der anderen auszuliefern behob das, aber dann mussten die Maschinen warten.

## Warum die Triage feststeckte

Am 17. Dezember kam die Regel „PRIO-01 zuerst“: Keine andere Anfrage startet, solange eine Anfrage mit Priorität 1 wartet. Am nächsten Morgen froren zwei blockierte Anfragen mit Priorität 1 50 von 53 Anfragen in der Warteschlange ein.

## Der Trick des Tages

Am 18. Dezember erhöhten wir die Prioritätsnummer jeder offenen Anfrage um 1, aber 5 blieb 5. Priorität 1 war damit frei für die Reparatur.

## Das Comeback

Seit dem 17. Dezember liefern unsere Maschinen Änderungen wieder parallel aus. Der Eigentümer sagte: „gut, jetzt ist die Geschwindigkeit SICHTBAR“.

## Lektion: zwei Reviewer

Eine Änderung mit Priorität 1 oder eine Änderung mit mehr als 300 Zeilen bekommt zwei Reviewer. Einer beurteilt den Code, der andere führt die Tests aus.

## Als Nächstes: der Ablauf als Code

LangGraph beschreibt unseren Auslieferungsprozess jetzt als Code.

## Rekursive Selbstverbesserung

Rekursive Selbstverbesserung bedeutet, dass ein System den Prozess verbessert, der das System verbessert. Der spool-hub tut genau das: Seine Agenten ändern die Werkzeuge, die ihre nächsten Änderungen ausliefern.

Von 2026-12-16T00:00Z bis 2026-12-23T00:00Z erhielt `master` 782 Commits. Davon änderten 499 die Auslieferungswerkzeuge, 151 das Produkt und 17 beides.

Wir haben drei Probleme gemessen:

- Eine Änderung wurde 6-mal abgelehnt, weil `master` inzwischen weitergezogen war, und jeder neue Prüflauf dauerte etwa 45 Minuten. Fremde Änderungen erzwingen keinen neuen Lauf mehr (`db0386e3fb`). Die Wirkung ist noch nicht gemessen.
- Innerhalb von 24 Stunden warteten 37 von 141 Prüfläufen auf einer Maschine insgesamt 11,3 Stunden. Jeder Lauf wartet jetzt nur noch einmal (`1f30f2044a`). Die Wirkung ist noch nicht gemessen.
- Vier Browser-Testläufe waren größer als nötig und verbrauchten 678,2 Minuten Runner-Zeit. In einer Wiederholung brauchte jeder Lauf 1 Job statt 8 (`76124c21a7`).

Die Richtung gibt aber weiterhin der Eigentümer vor.

Sie behalten die Kontrolle - die KI kümmert sich um die Details.

Spool Hub ist Open Source (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl).

operated by [Csitea Oy AB](https://csitea.net)
