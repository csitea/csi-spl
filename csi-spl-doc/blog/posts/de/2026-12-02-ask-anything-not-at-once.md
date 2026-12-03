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
Spool-Hub betreibt KI-Agenten rund um die Uhr, damit Hardware ausgelastet bleibt — bei voller Kontrolle durch den Endnutzer.

Aktive **Discussion loops** (8.000-Zeichen-Prompts, 11 Auslöser, stündliche/tägliche Zeitpläne, 12 Läufe/Stunde) und Jitter bei WebSocket-Laufzeiten (4–5 Min.) mit Wiederverbindungs-Backoffs drosseln die Last; bei **Scheduled tasks** sind Speicher und feste Aktionen fertig (KI-Läufe, Cron und UI geplant). Die Nachfrage übersteigt endliche Rechner und Kontingente, daher wartet Arbeit — zumindest noch.

## 1. 📬 Vom Beitrag zur geschnittenen Aufgabe

Der **Dispatch-Lease-Halter** übernimmt Beiträge (3-Min.-Ziel, verzögert nach 5 Min.), antwortet oder reiht eine Bahn ein und führt den Thread. Der **Orchestrator** entscheidet, platziert/rotiert Bahnen, schließt Arbeit ab und führt geschützte Produktionsschritte aus. Arbeit wird in **Epic**, **Git-Spezifikation** und **ein Issue pro Bahn** geteilt (kein Issue ohne Epic und Spezifikation; eine kleine Aufgabe/Worktree).

## 2. 🚦 Warteschlange, Last, Kontingente und Workspaces

Anfragen reihen sich nach **(1) Diskussionspriorität (`1`–`5`, Standard `3`)**, **(2) Klasse** (`ci`, `urgent`/`bypass`, `refactor`, `bug`, `feature`) und **(3) Wartezeit**.

Bahnen starten auf gesunden Rechnern unter **Kernlast-Ziel** (CI-belastete nehmen weniger), **40 Agentenfenstern**, **dynamischer täglicher Lastverteilung pro Workspace** und **wöchentlichen Anbieter-Kontingenten** (90% Standard; 95% Grok/Review; Ausweichmodell nach **2 Fehlversuchen**). Helfer folgen der Elternpriorität (`3,2,1,0,0`); P1-Verdrängung ist spezifiziert, noch nicht verdrahtet.

## 3. 🌙 Nächtliches Refactoring, schnelle Features am Tag

Refactoring und Fehlerbehebung laufen dauerhaft, wobei Refactoring nachts läuft, damit Tages-Hardware Features schnell baut, prüft und ausliefert. 24h-Bänder: **20–30% Refactoring, 20–30% Bugs, 40–100% Features**; tagsüber (07:00–20:00 `Europe/Berlin`): **10–20% / 15–20% / 60%+** plus Werktags-Refactoring-Sperre (08:00–20:00); nachts (20:00–07:00): **40–60% Refactoring, 30–40% Bugs**.

## 4. 🎛️ Pause, diss und Archivieren

**Pause** stoppt Antworten, hält Warteschlangen-Anfragen, sichert offene Änderungen, setzt Issues auf `onhold` und gibt Bahnen bis **Resume** frei; **`diss`** verwirft Issues; **Archive** setzt offene Issues auf `diss` und gibt Bahnen frei. Produktions-Deploys warten auf menschliches GO.

## 5. 👀 Steuern über Lanes

**Monitoring → Lanes** (`State = Queued`) listet **Discussion**, **Issues**, **`pos`** (`n/total`) und **Priorität `1`–`5`** (sortiert nach Priorität, `pos`). Speichern liest die Warteschlange sofort neu (`"Priority 2 saved; the queue is read again"`). Ohne Priorität entscheidet die KI — füllt Kontextfenster von Orchestrator/Dispatcher und verbrennt Token, ohne dass etwas passiert.

## 6. ⏳ Eine gut organisierte Zeitmaschine

Spool-Hub wird zur gut organisierten Zeitmaschine: Schreiben Sie alles auf, was Sie wollen, beobachten und triagieren Sie Diskussionen und Issues, um die Umsetzung Ihrer Wünsche zu steuern — geleitet von einem persönlichen Motto:

01. Tagträumen
02. wissen, was man will
03. es wirklich wollen
04. sich verpflichten, Zeit und Geld investieren
05. wissen, wie es geht
06. es können
07. es tatsächlich tun
08. nichts bereuen, es getan zu haben
09. weitermachen

## 🎯 Fazit

Sie behalten die Kontrolle — die KI übernimmt die Details.

Spool Hub ist Open Source (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl).

operated by [Csitea Oy AB](https://csitea.net)
