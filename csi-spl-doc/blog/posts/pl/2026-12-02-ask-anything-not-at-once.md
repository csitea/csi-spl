---
id: 2026-12-02-ask-anything-not-at-once
lang: pl
type: news
title: "Możesz poprosić spool-hub o wszystko, ale nie dostaniesz wszystkiego NARAZ ... na razie"
summary: "Spool-Hub uruchamia agentów AI 24/7, ale ograniczone maszyny i limity ustawiają pracę w kolejce priorytetów — z pełną kontrolą użytkownika."
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: a-930
agy_review: a-930
tags: [spool-hub, agents, queue, automation, open-source]
draft: true
---
Spool-Hub uruchamia agentów AI 24/7, aby sprzęt stale pracował—przy pełnej kontroli użytkownika końcowego.

**Pętle dyskusji** (prompty do 8000 znaków, 11 wyzwalaczy, harmonogramy godzinowe/dzienne, 12 uruchomień/godz.) i rozproszony czas życia WebSocket (4–5 min) z opóźnieniami ponownego łączenia regulują obciążenie; **Zaplanowane zadania** mają magazyn i stałe akcje (uruchomienia AI, cron, UI w planach). Popyt przekracza zasoby i limity, więc praca czeka—na razie.

## 1. 📬 Od wpisu do podzielonej pracy

**Posiadacz dzierżawy dyspozytorskiej** przejmuje wpisy (cel 3 min, opóźnione po 5 min), odpowiada lub kolejkuje linię i prowadzi wątek. **Orkiestrator** decyduje, przydziela/rotuje linie, zamyka pracę i wykonuje ograniczone kroki produkcyjne. Praca dzieli się na **epik**, **specyfikację git** i **jedno zgłoszenie na linię** (żadnego bez epika/specyfikacji; małe zadanie/worktree).

## 2. 🚦 Kolejka, obciążenie, limity i przestrzenie robocze

Zlecenia ustawiają się według **(1) priorytetu dyskusji (`1`–`5`, domyślnie `3`)**, **(2) klasy** (`ci`, `urgent`/`bypass`, `refactor`, `bug`, `feature`) i **(3) czasu oczekiwania**.

Linie startują na sprawnych maszynach poniżej **celu obciążenia rdzeni** (zajęte CI biorą mniej), **40 okien agentów**, **dynamicznego dziennego przydziału obciążeń na przestrzeń roboczą** i **tygodniowych limitów dostawców** (90% domyślnie; 95% grok/przegląd; zapas po **2 nieudanych próbach**). Pomocnicy dziedziczą priorytet rodzica (`3,2,1,0,0`); wywłaszczanie P1 opisane, niepodpięte.

## 3. 🌙 Nocna refaktoryzacja, szybkie funkcje w dzień

Refaktoryzacja i poprawki błędów trwają stale, a refaktoryzacja biegnie nocą, by sprzęt w dzień szybko budował, weryfikował i wdrażał funkcje. Pasma 24h: **20–30% refaktoryzacja, 20–30% błędy, 40–100% funkcje**; dzień (07:00–20:00 `Europe/Berlin`): **10–20%/15–20%/60%+** plus robocza pauza (08:00–20:00); noc (20:00–07:00): **40–60% refaktoryzacja, 30–40% błędy**.

## 4. 🎛️ Wstrzymaj, diss i archiwizuj

**Wstrzymaj** zatrzymuje odpowiedzi, blokuje zlecenia, zapisuje niezapisaną pracę, ustawia zgłoszenia `onhold` i zwalnia linie do **Wznów**; `diss` odrzuca zgłoszenia; **Archiwizuj** oznacza otwarte `diss`, zwalniając linie. Wdrożenia produkcyjne czekają na ludzkie GO.

## 5. 👀 Sterowanie z Linii

**Monitorowanie → Linie** (`Stan = W kolejce`) pokazuje **Dyskusja**, **Zgłoszenia**, **`poz.`** (`n/total`) i **priorytet `1`–`5`** (wg priorytetu, `poz.`). Zapis natychmiast odczytuje kolejkę (`"Priorytet 2 zapisany; kolejka jest odczytywana ponownie"`). Bez priorytetu decyduje AI—zapełniając okna kontekstu orkiestratora/dyspozytora i paląc tokeny bez efektu.

## 6. ⏳ Dobrze zorganizowana maszyna czasu

Spool-Hub staje się dobrze zorganizowaną maszyną czasu: zapisz wszystko, czego chcesz, a potem obserwuj i sortuj dyskusje oraz zgłoszenia, kierując realizacją celów—według osobistego motta:

01. marzyć na jawie
02. wiedzieć, czego się chce
03. naprawdę tego chcieć
04. zobowiązać się, zainwestować czas i pieniądze
05. wiedzieć, jak to zrobić
06. umieć to zrobić
07. naprawdę to zrobić
08. nie żałować, że się to zrobiło
09. iść dalej

## 🎯 Podsumowanie

Ty zachowujesz kontrolę—AI zajmuje się szczegółami.

Spool Hub to open source (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl).

operated by [Csitea Oy AB](https://csitea.net)
