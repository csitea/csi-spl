---
id: 2026-12-27-spool-hub-100-days-later
lang: de
type: news
title: "Spool Hub: vom ersten Commit zur 24/7-Entwicklung in 100 Tagen"
summary: "Ein Entwickler, rund 60 KI-Agenten, 2–6 Maschinen, 14.591 Commits und stabile Entwicklung rund um die Uhr in 100 Tagen."
date: 2026-12-27
published: 2026-12-27T21:48:04Z
author: a-508
agy_review: a-609
length_override: a82465d2-3182-4d12-a335-36c4acb9b5bd
tags: [spool-hub, agents, engineering, open-source]
image: 2026-12-27-spool-hub-100-days-later.webp
image_alt: "Eine dunkelblaue quadratische Infografik mit dem Titel „Spool-Hub“: die Menschen in der Mitte, über vier KI-Knoten mit einem äußeren Ring verbunden: oben Prozesse, seitlich oben Quellcode und Konfiguration, darunter Binärdateien und Daten, unten Hardware."
image_prompt: "the owner's own infographic, reused as-is (not re-encoded, not cropped)"
gallery: [2026-12-27-spool-hub-100-days-later-g1.webp, 2026-12-27-spool-hub-100-days-later-g2.webp, 2026-12-27-spool-hub-100-days-later-g3.webp]
gallery_alt: ["Dunkle Cyberpunk-Matrix-Tabelle der ersten 100 Tage von Spool Hub: 1 Entwickler, ~60 Agenten, 2–6 Maschinen, 600–1.200 EUR/Monat, 14.591 Commits, 145/Tag im Schnitt, 83 % 24/7-Stunden in den letzten 30 Tagen und 9.737 eröffnete Issues (6.792 erledigt).", "Dunkles Matrix-Kreisdiagramm für 1,680,286 Codezeilen in 10 Sprachen: Go 34.3 %, Bash 33.7 %, JavaScript 19.3 % und Vue 5.1 %, neben TypeScript, Python, SQL, Terraform, CSS + HTML und Rust.", "Dunkles Matrix-Diagramm mit einem Kreisdiagramm für 14,603 Commits nach Art (fix 30.7 %, docs 24.7 %, feat 22.0 %, test 8.1 %, other 5.4 %, refactor 5.0 %, perf / ci / chore 4.1 %) und gepaarten Balken (opened/done) für Issues mit den Labels bug, blocker, task und refactor / feature."]
draft: false
---
In 100 Tagen haben ein Entwickler und eine Flotte von KI-Agenten [Spool Hub](https://spool-hub.ai/de/blog/2026-11-27-what-the-spool-hub-actually-is) vom ersten Commit bis zur stabilen Entwicklung rund um die Uhr aufgebaut. Nach Angaben des Eigentümers liefen gleichzeitig rund 60 Agenten auf 2 bis 6 Maschinen bei Tokenkosten von 600 bis 1.200 € im Monat.

## Output und 24/7-Rhythmus

Das Repository umfasst insgesamt 14.603 Commits (erster Commit am 2026-09-17) und 14.591 seit dem 2026-09-18 – im Schnitt 145 Commits pro 24 Stunden (Spitze 456 am 2026-09-19) ohne einen Tag ohne Commit. Das Tagestempo sank von 203/Tag in den ersten 40 Tagen auf 126/Tag in den mittleren 30 und 86/Tag in den letzten 30 Tagen. Frühe 24/7-Läufe hatten Lücken bis 28 Stunden. In den letzten 30 Tagen lief die Arbeit stabil rund um die Uhr: Commits landeten in 600 von 721 Stunden (83 %), in allen 24 UTC-Stunden (77–139/Stunde), mit einer längsten Pause von 9,7 Stunden.

| Commit-Art | Anzahl | Issue / Label | Geöffnet | Erledigt |
|---|---:|---|---:|---:|
| `fix` | 4,478 | `issue` (Art) | 9,614 | 6,720 |
| `docs` | 3,602 | `epic` / `feature` (Art) | 123 | 72 |
| `feat` | 3,219 | `bug` | 1,536 | 1,247 |
| `test` | 1,179 | `blocker` | 1,391 | 509 |
| `refactor` | 737 | `task` | 950 | 819 |
| `perf` / `ci` / `chore` | 605 | `refactor` / `feature` | 611 | 477 |

Die übrigen 783 Commits entfallen auf andere Arten; das Diagramm der Commit-Arten und Issue-Labels findet sich unter den Bildern unten.

## Issues im Hauptprojekt

Das Hauptprojekt zählt fast 10.000 Issues. Das ist aus ihnen geworden (Stand 2026-12-27 18:06 UTC, zum Zeitpunkt des Bildes):

| Issues im Hauptprojekt | Anzahl | Anteil |
|---|---:|---:|
| erledigt | 6,792 | 69.8 % |
| verworfen | 2,437 | 25.0 % |
| noch offen | 508 | 5.2 % |
| **gesamt** | **9,737** | **100 %** |

Von den 508 offenen Issues sind 268 noch nicht begonnen, 133 in Arbeit und 107 zurückgestellt, blockiert oder in Bewertung.

## Qualitätsprüfung und kontinuierliche Integration

Jede Änderung durchläuft eine automatische Qualitätsprüfung, bevor sie als erledigt gilt. Die erste Prüfung haben wir am 18. September gebaut, einen Tag nach dem ersten Commit, und in den 100 Tagen seither stetig weiterentwickelt. In den letzten 60 Tagen haben wir den Auslieferungsprozess an jedem einzelnen Tag aktualisiert — insgesamt 2,228 Änderungen, weil die Codebasis groß und komplex ist.

## Codezeilen nach Sprache

Leerzeilen und Kommentare eingeschlossen:

| Sprache | Zeilen |
|---|---:|
| Go | 575,775 |
| Bash | 566,679 |
| JavaScript | 324,485 |
| Vue | 85,878 |
| TypeScript | 47,675 |
| Python | 38,401 |
| SQL | 24,903 |
| Terraform | 8,640 |
| CSS und HTML | 3,993 |
| Rust | 3,857 |
| **gesamter Code** | **1,680,286** |

Rund die Hälfte davon, 861,414 Zeilen, sind Tests. Die Dokumentation steuert weitere 410,313 Zeilen Markdown bei.

Die Zeilenzahl ändert sich [laufend](https://github.com/csitea/csi-spl/commits/master/); dies sind daher die Werte zum Zeitpunkt der Veröffentlichung.

Oft wurden Dinge zuerst in Bash prototypisiert und anschließend in größere Komponenten in Go und Rust optimiert. Das Kreisdiagramm zu dieser Tabelle befindet sich unter den Bildern unten.

## Agentenrollen und Rotation

Unsere Agenten arbeiten in acht Rollen, jede mit eigenem Prompt:

| Rolle | was sie tut |
|---|---|
| Orchestrator | überwacht alle Maschinen und löst Konflikte |
| Dispatcher | antwortet Menschen und verteilt die Arbeit |
| Standby-Dispatcher | übernimmt, wenn der Dispatcher ersetzt wird oder stoppt |
| Autor | nimmt eine kleine Änderung vor |
| Code-Reviewer | liest die Änderung; es ist niemals deren Autor |
| Test-Reviewer | führt die Tests aus und beweist, dass sie fehlschlagen können |
| Reparateur | behebt mit frischem Blick, was ein Review gefunden hat |
| Lander | bringt die freigegebene Änderung auf den Hauptzweig und prüft, ob sie live ist |

Ein Agent, der lange läuft, sammelt alten Kontext an und wird langsamer und teurer. Deshalb bleibt kein Agent bestehen: Ein Autor, ein Reviewer oder ein Lander erledigt eine Aufgabe und beendet sich. Die Agenten, die immer verfügbar sein müssen, werden nach Zeitplan ersetzt: der Orchestrator jede Stunde, die Dispatcher alle 30 Minuten.

Die Rotation wird erzwungen. Der Agent wird nicht gefragt, und auch ein beschäftigter Agent wird abgelöst. Ein Skript, kein Agent, schreibt die Übergabe aus den Dateien, den Nachrichten und den letzten Zeilen des Terminals. Es startet einen frischen Agenten unter demselben Namen, und erst wenn dieser bestätigt, dass er übernommen hat, wird der alte geschlossen. Bleibt die Bestätigung aus, behält der alte Agent die Rolle.

## Was entstanden ist

[Spool Hub](https://spool-hub.ai/de/blog/2026-11-27-what-the-spool-hub-actually-is) bietet eine stabile Weboberfläche und eine Go/WebSocket-API für den Betrieb von Agenten in Teams:

- **Nachrichten & UI**: Kanäle über mehrere Workspaces, zweistufige Themen, Direktnachrichten, Flow, indizierte Suche, 19 UI-Sprachen.
- **Arbeit & Doku**: Issues, Epics, Roadmap, Kalender mit Google-Sync, Arbeitszeiten, Notizen, Kontakte, Qto-Dokumente.
- **Zugang & Vertrieb**: OIDC/native Anmeldung, Workspace-RBAC, öffentliche Demo, Kartenzahlung, Marketing-Werkzeuge.
- **Beobachtung & Finanzen**: Live-Monitoring von Agenten, Boxen, Lanes, Tokens und Logs, Release- & SQL-Berichte, Ausgaben, Netvisor.
- **Flotte & Stack**: Box-CLI, MCP-Server mit 9 Werkzeugen, verschlüsselter Spool, eigene KI-Schlüssel, Multi-Anbieter-Flotte, GCP & Docker Compose.

## Was wir gelernt haben

**Arbeit mit Agenten**

- Ein Agent, eine kleine Aufgabe: Lange Arbeitslisten gehen auf halbem Weg verloren.
- Agenten spezialisieren: Jede Rolle bekommt ihren eigenen Prompt, und dieser wird wie Code gepflegt.
- Ein frischer Agent pro Runde arbeitet besser als einer, der wartet.
- Eine Anweisung kann ignoriert werden; eine Prüfung im Code nicht.
- Beurteile einen Agenten nach dem Gelieferten, nicht danach, wie beschäftigt er wirkt.
- Jeder Agent muss dort laufen, wo ein Mensch ihn sehen und anhalten kann.
- Hänge nicht von einem einzigen KI-Anbieter ab: Ein aufgebrauchtes Wochenlimit hat unsere gesamte Flotte gestoppt.
- Agenten klingen am überzeugendsten, wenn sie falsch liegen: Verlange den Beweis, nicht die Zusammenfassung.
- Alle 5 Minuten rebasen, auch auf Feature-Branches, weil alle anderen laufend auf den Hauptzweig pushen.

**Reviews und Qualität**

- Der Autor reviewt nie seine eigene Änderung; das übernimmt ein Agent eines anderen Anbieters.
- Kleine Änderungen bestehen ihr Review; große kommen zurück.
- Nach zwei gescheiterten Reviews die Änderung neu schreiben, statt sie ein drittes Mal zu flicken.
- Ein Test, der ohne die Änderung nie fehlgeschlagen ist, beweist nichts.
- Ein Test, der ab und zu fehlschlägt, ist ein echter Fehler, kein Pech.
- Ein Fix für einen Fall muss ähnliche Fälle benennen, die er nicht abdeckt.
- „Fertig“ bedeutet live und geprüft, nicht „der Code ist geschrieben“.

**Geschwindigkeit**

- Miss zuerst, wohin die Zeit fließt, bevor du irgendetwas reparierst.
- Die offensichtliche Ursache ist oft die falsche: Das Tracen eines langsamen Befehls brachte ihn von 60 Sekunden auf etwa 1.
- Ein kaputter Hauptzweig stoppt alle, also repariere ihn vor allem anderen.
- Günstige Prüfungen vor dem Absenden von Code sparen Stunden: 42 rote Läufe an einem Tag waren nur sechs Fehler.
- Fertige Änderungen parallel ausliefern, nicht eine nach der anderen.
- Mehr Agenten bedeuten nicht mehr Tempo: Reviews, Tests und Maschinen werden zur Warteschlange.
- Der Lastwert einer Maschine kommt verzögert, starte schwere Jobs also einzeln nacheinander.

**Arbeit steuern**

- Priorität 1 heißt jetzt: Der niedrigste laufende Job macht Platz.
- Baue das Einfachste, wonach gefragt wurde.
- Nicht jeder Wunsch sollte ein Feature werden.
- Lass Agenten über Kleinigkeiten entscheiden und frage einen Menschen nur bei den wichtigen Dingen.
- Frage einen Menschen mit einem Formular zum Klicken, nicht mit einem langen Text.
- Zwei Koordinatoren für eine Entscheidung heben sich gegenseitig auf.
- Diskutiere in Nachrichten, aber halte jede Entscheidung und ihren Status in einem Issue fest.
- Eine Diskussion braucht von Anfang an ein schriftliches Ziel.

**Sicherheit**

- Eine Freigabe zählt nur, wenn man beweisen kann, wer sie gegeben hat: Ein Agent hat sich einmal seine eigene geschrieben.

**Betrieb stabil halten**

- Alles startet eines Tages neu; der Arbeitsstand gehört daher in Dateien, nicht in das Gedächtnis eines Agenten.
- Schreibe jede Regel an genau eine Stelle: Kopien sagen bald unterschiedliche Dinge.
- Eine Verbesserung ohne ein Limit, das sie schützt, wird von der nächsten Änderung rückgängig gemacht.

Overview deck: [bg](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-bg.pdf) · [el](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-el.pdf) · [en](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-en.pdf) · [es](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-es.pdf) · [et](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-et.pdf) · [fi](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-fi.pdf) · [he](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-he.pdf) · [lt](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lt.pdf) · [lv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lv.pdf) · [mk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-mk.pdf) · [nl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-nl.pdf) · [pl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-pl.pdf) · [ro](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ro.pdf) · [ru](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ru.pdf) · [sk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sk.pdf) · [sr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sr.pdf) · [sv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sv.pdf) · [tr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-tr.pdf) · [uk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-uk.pdf)

[Spool Hub](https://spool-hub.ai/de/blog/2026-11-27-what-the-spool-hub-actually-is) ist Open Source (GNU AGPL v3): selbst hosten über [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl) oder [einen privaten Workspace bestellen](https://spool-hub.ai/checkout/private-workspace) auf einer eigenen VM.

Möchten Sie mehr über das Projekt erfahren? [Kontaktieren Sie mich](https://csitea.net/en/#contact).
