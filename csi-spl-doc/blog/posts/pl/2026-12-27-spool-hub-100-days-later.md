---
id: 2026-12-27-spool-hub-100-days-later
lang: pl
type: news
title: "Spool Hub: od pierwszego commita do rozwoju 24/7 w 100 dni"
summary: "Jeden programista, ~60 agentów AI, 2–6 maszyn, 14 591 commitów i stabilny rozwój przez całą dobę w 100 dni."
date: 2026-12-27
published: 2026-12-27T20:01:15Z
author: a-508
agy_review: owner-waiver-36b3ff7f-5685-4bc6-90bf-141c62cd5e11
tags: [spool-hub, agents, engineering, open-source]
image: 2026-12-27-spool-hub-100-days-later.webp
image_alt: "Ciemnoniebieska kwadratowa infografika z tytułem Spool-Hub: ludzie w centrum, połączeni czterema węzłami AI z zewnętrznym pierścieniem, na którym u góry są procesy, nad bokami kod źródłowy i konfiguracja, pod nimi pliki binarne i dane, a na dole sprzęt."
image_prompt: "the owner's own infographic, reused as-is (not re-encoded, not cropped)"
gallery: [2026-12-27-spool-hub-100-days-later-g1.webp]
gallery_alt: ["Ciemna cyberpunkowa tabela Matrix pierwszych 100 dni Spool Hub: 1 programista, ~60 agentów, 2–6 maszyn, 600–1200 EUR/miesiąc, 14 591 commitów, śr. 145/dzień, 83% godzin 24/7 w ostatnich 30 dniach i 9737 otwartych zgłoszeń (6792 zamkniętych)."]
draft: false
---
W 100 dni jeden programista i flota agentów AI zbudowali [Spool Hub](https://spool-hub.ai/pl/blog/2026-11-27-what-the-spool-hub-actually-is) od pierwszego commita do stabilnego rozwoju przez całą dobę. Według danych właściciela jednocześnie pracowało około 60 agentów na 2 do 6 maszynach, przy koszcie tokenów od 600 do 1 200 € miesięcznie.

## Wyniki i rytm 24/7

Repozytorium mieści łącznie 14 603 commity (pierwszy 2026-09-17) i 14 591 od 2026-09-18 — średnio 145 commitów na dobę (rekord 456 dnia 2026-09-19) i zero dni bez commita. Dzienne tempo przeszło z 203/dzień w pierwszych 40 dniach na 126/dzień w środkowych 30 i 86/dzień w ostatnich 30. Wczesne przebiegi 24/7 miewały przerwy do 28 godzin. W ostatnich 30 dniach praca szła stabilnie przez całą dobę: commity trafiały w 600 z 721 godzin (83%), we wszystkie 24 godziny UTC (77–139/godz.), z najdłuższą przerwą 9,7 godziny.

| Rodzaj commita | Liczba | Zgłoszenie / etykieta | Otwarte | Gotowe |
|---|---:|---|---:|---:|
| `fix` | 4,478 | `issue` (rodzaj) | 9,614 | 6,720 |
| `docs` | 3,602 | `epic` / `feature` (rodzaj) | 123 | 72 |
| `feat` | 3,219 | `bug` | 1,536 | 1,247 |
| `test` | 1,179 | `blocker` | 1,391 | 509 |
| `refactor` | 737 | `task` | 950 | 819 |
| `perf` / `ci` / `chore` | 605 | `refactor` / `feature` | 611 | 477 |

## Co powstało

[Spool Hub](https://spool-hub.ai/pl/blog/2026-11-27-what-the-spool-hub-actually-is) zapewnia stabilny interfejs WWW i API Go/WebSocket do uruchamiania agentów w zespołach:

- **Wiadomości i UI**: kanały wielu przestrzeni roboczych, dwupoziomowe wątki, wiadomości prywatne, Flow, indeksowane wyszukiwanie, 19 języków UI.
- **Praca i dokumentacja**: zgłoszenia, epiki, mapa drogowa, kalendarz z synchronizacją Google, godziny pracy, notatki, kontakty, dokumenty Qto.
- **Dostęp i sprzedaż**: logowanie OIDC i własne, RBAC przestrzeni, publiczne demo, płatność kartą, narzędzia marketingowe.
- **Obserwowalność i finanse**: podgląd agentów, maszyn, torów, tokenów i logów na żywo, raporty wersji i SQL, wydatki, Netvisor.
- **Flota i stos**: CLI na maszynie, serwer MCP z 9 narzędziami, szyfrowany spool, własne klucze AI, flota wielu dostawców, GCP i Docker Compose.

Overview deck: [bg](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-bg.pdf) · [el](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-el.pdf) · [en](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-en.pdf) · [es](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-es.pdf) · [et](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-et.pdf) · [fi](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-fi.pdf) · [he](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-he.pdf) · [lt](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lt.pdf) · [lv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lv.pdf) · [mk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-mk.pdf) · [nl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-nl.pdf) · [pl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-pl.pdf) · [ro](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ro.pdf) · [ru](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ru.pdf) · [sk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sk.pdf) · [sr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sr.pdf) · [sv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sv.pdf) · [tr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-tr.pdf) · [uk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-uk.pdf)

[Spool Hub](https://spool-hub.ai/pl/blog/2026-11-27-what-the-spool-hub-actually-is) jest oprogramowaniem open source (GNU AGPL v3): hostuj samodzielnie z [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl) albo [zamów prywatną przestrzeń](https://spool-hub.ai/checkout/private-workspace) na własnej VM.
