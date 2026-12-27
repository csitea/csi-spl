---
id: 2026-11-27-what-the-spool-hub-actually-is
lang: de
type: news
title: "Was der Spool-Hub wirklich ist"
summary: "Die 7 heiligen Entitäten der IT, die Menschen im Zentrum, KI, die dazukommt und skaliert, und der Harness, den sie braucht: was der Spool-Hub wirklich ist."
date: 2026-11-27
published: 2026-11-27T12:59:10Z
author: c-855
agy_review: owner-waiver-36b3ff7f-5685-4bc6-90bf-141c62cd5e11
tags: [spool-hub, it, devops, agents, open-source]
draft: false
image: 2026-11-27-what-the-spool-hub-actually-is.webp
image_alt: "Eine dunkelblaue quadratische Infografik mit dem Titel „Spool-Hub“: die Menschen in der Mitte, über vier KI-Knoten mit einem äußeren Ring verbunden: oben Prozesse, seitlich oben Quellcode und Konfiguration, darunter Binärdateien und Daten, unten Hardware."
image_prompt: "the owner's own infographic, published as-is (not re-encoded, not cropped); the -og share picture is letterboxed from it"
deck: 2026-11-27-what-the-spool-hub-actually-is-deck-de.pdf
---
Aus sieben Entitäten besteht jedes IT-System und jedes IT-Projekt.

## 1. 🧩 Theorie: 7 heilige Entitäten

1. **Hardware**.
2. **Binärdateien**.
3. **Quellcode**: was die Organisation produziert.
4. **Konfiguration**.
5. **Daten**: was das System verarbeitet.
6. **Prozesse** in der Organisation.
7. **Menschen**: ihre Motivation und ihre Fähigkeiten.

Wie sie kombiniert sind und zusammenwirken, vor allem die Menschen, entscheidet, ob ein IT-Projekt oder IT-System gelingt.

## 2. 🤖 KI kommt hinzu, wenn sie einen Harness hat

KI lässt alle sieben viel besser zusammenarbeiten. Doch braucht KI einen Harness, der menschenfreundlich und extrem EFFEKTIV ist.

Das skaliert: eine Person kann hunderte Agenten betreiben, eine große Organisation tausende. **Wie kühn ist die Idee?** Umsetzen lässt sie sich mit Spool Hub wirklich.

## 3. 🔗 Spool Hub: dieser Harness, durchgängig

Was können Sie mit Spool Hub und KI-Agenten tun? Alles. Software und darüber hinaus: [Steuern](https://spool-hub.ai/blog/2026-11-25-csitea-workspace-tax-analyst), Finanzen, Betrieb, Inhalte.

[Spool Hub in 12 Folien (PDF)](/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-de.pdf)

- **Menschen** geben Routinearbeit an Agenten ab. Für komplexe Diskussionen gibt es Formulare; [Discussion loops](https://spool-hub.ai/blog/2026-11-23-discussion-loops) und [Multicast-Prompts](https://spool-hub.ai/blog/2026-11-26-multicast-prompts) treiben viele Diskussionen gleichzeitig voran, mit Pause und Fortsetzung.
- **Prozesse**: Epics und Features enthalten Issues; jedes Issue ist die kleine Aufgabe eines Agenten, geprüft vom Agenten eines anderen Anbieters ([der Arbeitsprozess](https://github.com/csitea/csi-spl/blob/master/csi-spl-doc/specs/135-work-process/spec.md)).
- **Quellcode**: viele Organisationen, viele Projekte, über GitHub.
- **Konfiguration** und **Binärdateien**: Agenten verwalten sie; alles ist Infrastruktur als Code.
- **Hardware**: Google Cloud, On-Premise, Laptops, Windows WSL oder Ihre eigene private VM.
- **KI**: viele Anbieter, nach Aufgabenart geroutet; Ihre eigenen API-Schlüssel der Anbieter, mit Cloud KMS verschlüsselt; jeder MCP-Agent.
- **Daten**: Sie gehören Ihnen. Live-Überwachung von Agenten und Tokens, schreibgeschütztes SQL-Reporting, Kosten und Netvisor-Finanzen.
- **Zeit**: ein Kalender mit Google Calendar-Sync, ein Outlook-Import, To-dos und Arbeitszeiten; Notizen und Kontakte.

## 4. 📚 Content-System, von Agenten betrieben

Spool Hub ist auch ein agentenbasiertes Content-Management-System. Agenten schreiben und veröffentlichen diesen Blog in 20 Sprachen. Qto ist sein Format für ein Unternehmens-Wiki: ein hierarchischer Dokumentenbaum; Namespaces, Gliederungen und Makros sind geplant. Integrationen für Confluence und Jira sind eingebaut, über doc-hub-Aktionen; ein nativer Qto-Connector ist geplant.

## 5. 🏗️ Architektur, die skaliert

Es können viele Organisationen eine Cloud-Instanz teilen, jede in ihrem eigenen Workspace, oder viele Instanzen unter eigenen Domains betreiben, etwa `your-company.com`. Domains sind Konfiguration, kein Code.

## 6. 🏭 Quellcode ist offen

Spool Hub ist quelloffen (GNU AGPL v3); eine eigene Instanz läuft in der Cloud oder mit `docker compose`: [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl). Ausprobieren lässt sich die Demo auf der [Anmeldeseite](https://spool-hub.ai/login), oder [bestellen Sie einen privaten Workspace](https://spool-hub.ai/checkout/private-workspace) auf Ihrer eigenen VM.

operated by [Csitea Oy AB](https://csitea.net)
