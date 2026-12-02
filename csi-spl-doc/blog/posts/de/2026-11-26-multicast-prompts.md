---
id: 2026-11-26-multicast-prompts
lang: de
type: news
title: "Multicast in Spool-Hub: ein Prompt, viele Diskussionen"
summary: "Vom Chat-Prompt per Copy-and-paste zu einem Prompt an 141 Diskussionen auf einmal: wie Multicast funktioniert, was es spart und was kommt."
date: 2026-11-26
published: 2026-12-01T13:12:25Z
author: c-995
agy_review: owner-waiver-36b3ff7f-5685-4bc6-90bf-141c62cd5e11
tags: [spool-hub, agents, automation, productivity, open-source]
draft: false
image: 2026-11-26-multicast-prompts.webp
image_alt: "Eine Person am Laptop sendet einen Strahl, der sich in farbige Fäden zu Sprechblasen über Reihen kleiner Roboter an Schreibtischen aufteilt."
image_prompt: "the owner's own picture, published as-is (not re-encoded, not cropped); the -og share picture is centre-cropped from it"
---
Die Arbeit mit KI-Agenten hat sich in fünf Schritten entwickelt.

## 1. 🧭 Von einem Chat zu vielen Diskussionen

1. **Ein Chat-Prompt.** Sie kopieren hinein, kopieren heraus, fügen zurück ein: Sie sind die Zwischenablage.
2. **Ein Coding-Agent auf einem Rechner.** Er bearbeitet Dateien und führt Befehle aus, nur mit Ihren Rechten.
3. **Mehrere Agenten in Terminals.** Sie wechseln zwischen Sitzungen, um zu sehen, welcher auf Sie wartet.
4. **Ein Harness: der Spool Hub.** Jede Arbeit ist eine Diskussion, von Anfang bis Ende verfolgt. Doch ein Prompt geht noch an nur eine Diskussion.
5. **Multicast.** Ein Prompt geht an viele Diskussionen zugleich.

## 2. 📡 So senden Sie einen Prompt an viele Diskussionen

1. Kreuzen Sie in einem Kanal das Kästchen links an jeder Diskussionskarte an. Auf dem Handy: Karte lange drücken und **Select** wählen.
2. Oder tippen Sie ein Muster wie `^release` in das Filterfeld **Topic title** und kreuzen das Kästchen im Kopf an: Jede gelistete Diskussion ist ausgewählt.
3. Wechseln Sie in einen anderen Kanal und kreuzen Sie weitere an: Die Auswahl bleibt.
4. Klicken Sie in der Auswahlleiste auf **Multicast**, schreiben Sie den Prompt einmal und klicken Sie auf **Send to n topics**.

Jedes Ziel wird vorher geprüft; wird eines abgelehnt, geht nichts raus. Jede Diskussion erhält einen gewöhnlichen Beitrag, und ihr Agent antwortet dort.

## 3. ⏱️ Was es spart

39 Diskussionen einzeln nach dem Status zu fragen heißt 39-mal öffnen, einfügen, senden. Am 26. November kamen diese 39 Beiträge binnen 59 Sekunden an. Seitdem hat eine Person 27 Multicasts gesendet: 400 Beiträge in 225 Diskussionen, der größte an 141 zugleich.

## 4. 🔁 Multicast und Discussion loops

Eine Multicast-Kopie ist ein normaler Beitrag, also löst sie die [Discussion loops](https://spool-hub.ai/blog/2026-11-23-discussion-loops) jeder erreichten Diskussion aus:

- Diskussionen mit einem Loop auf das Stichwort „status“ berichten nach einem Multicast alle im Format dieses Loops.
- Ein Loop „nach jeder menschlichen Antwort“ wie „aktualisiere das Issue“ läuft in jedem Ziel.

Demnächst: ein Loop, der seinen Prompt an jede Diskussion sendet, deren Titel einem Muster entspricht, etwa täglich um 08:00, und Loops für einen ganzen Kanal.

## 5. 🔭 Was kommt

Diskussionen suchen, Treffer auswählen, Multicast. Auf ein Themen-Label klicken, seine Diskussionen kanalübergreifend auswählen, Multicast.

## 6. 🧠 Die Grenze sind Sie

Mit dem Spool Hub und genug Hardware könnte eine Person Tausende Agenten steuern. Heute erlaubt unsere eigene Regel 40 Agentenfenster pro Rechner. Die Grenze ist dann die eigene kognitive Kapazität, nicht das Werkzeug.

## 7. 🏭 Open Source

Spool Hub ist Open Source (GNU AGPL v3): Betreiben Sie Ihre eigene Instanz in der Cloud oder mit `docker compose`: [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl). Ein Demo-Konto? Kontakt über [csitea.net](https://csitea.net).

operated by [Csitea Oy AB](https://csitea.net)
