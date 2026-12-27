---
id: 2026-12-27-spool-hub-100-days-later
lang: pl
type: news
title: "Spool Hub: od pierwszego commita do rozwoju 24/7 w 100 dni"
summary: "Jeden programista, ~60 agentów AI, 2–6 maszyn, 14 591 commitów i stabilny rozwój przez całą dobę w 100 dni."
date: 2026-12-27
published: 2026-12-27T23:50:08Z
author: a-508
agy_review: a-609
length_override: a82465d2-3182-4d12-a335-36c4acb9b5bd
tags: [spool-hub, agents, engineering, open-source]
image: 2026-12-27-spool-hub-100-days-later.webp
image_alt: "Ciemnoniebieska kwadratowa infografika z tytułem Spool-Hub: ludzie w centrum, połączeni czterema węzłami AI z zewnętrznym pierścieniem, na którym u góry są procesy, nad bokami kod źródłowy i konfiguracja, pod nimi pliki binarne i dane, a na dole sprzęt."
image_prompt: "the owner's own infographic, reused as-is (not re-encoded, not cropped)"
gallery: [2026-12-27-spool-hub-100-days-later-g1.webp, 2026-12-27-spool-hub-100-days-later-g2.webp, 2026-12-27-spool-hub-100-days-later-g3.webp]
gallery_alt: ["Ciemna cyberpunkowa tabela Matrix pierwszych 100 dni Spool Hub: 1 programista, ~60 agentów, 2–6 maszyn, 600–1200 EUR/miesiąc, 14 591 commitów, śr. 145/dzień, 83% godzin 24/7 w ostatnich 30 dniach i 9737 otwartych zgłoszeń (6792 zamkniętych).", "Ciemny wykres kołowy Matrix dla 1,680,286 linii kodu w 10 językach: Go 34.3 %, Bash 33.7 %, JavaScript 19.3 % i Vue 5.1 %, obok TypeScript, Python, SQL, Terraform, CSS + HTML oraz Rust.", "Ciemny wykres Matrix pokazujący kołowy wykres 14,603 commitów według rodzaju (fix 30.7 %, docs 24.7 %, feat 22.0 %, test 8.1 %, other 5.4 %, refactor 5.0 %, perf / ci / chore 4.1 %) oraz pary słupków opened/done dla zgłoszeń bug, blocker, task i refactor / feature."]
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

Pozostałe 783 commity należą do innych rodzajów; wykres rodzajów commitów i etykiet zgłoszeń znajduje się wśród ilustracji poniżej.

## Zgłoszenia w głównym projekcie

Główny projekt ma niemal 10 000 zgłoszeń. Oto co się z nimi stało (stan na 2026-12-27 18:06 UTC, z chwili wykonania grafiki):

| zgłoszenia w głównym projekcie | liczba | udział |
|---|---:|---:|
| ukończone | 6,792 | 69.8 % |
| odrzucone | 2,437 | 25.0 % |
| wciąż otwarte | 508 | 5.2 % |
| **wszystkie** | **9,737** | **100 %** |

Z 508 otwartych zgłoszeń 268 nie zostało rozpoczętych, 133 jest w toku, a 107 jest wstrzymanych, zablokowanych lub w ocenie.

## Bramka jakości i ciągła integracja

Każda zmiana przechodzi przez automatyczną bramkę jakości, zanim zostanie uznana za ukończoną. Pierwszą bramkę zbudowaliśmy 18 września, dzień po pierwszym commicie, i rozwijaliśmy ją przez całe 100 dni. W ostatnich 60 dniach aktualizowaliśmy proces dostarczania dosłownie każdego dnia — łącznie 2,228 zmian, ponieważ baza kodu jest duża i złożona.

## Linie kodu według języka

Wraz z pustymi liniami i komentarzami:

| język | linie |
|---|---:|
| Go | 575,775 |
| Bash | 566,679 |
| JavaScript | 324,485 |
| Vue | 85,878 |
| TypeScript | 47,675 |
| Python | 38,401 |
| SQL | 24,903 |
| Terraform | 8,640 |
| CSS i HTML | 3,993 |
| Rust | 3,857 |
| **cały kod** | **1,680,286** |

Około połowy z tego, 861,414 linie, stanowią testy. Dokumentacja dodaje kolejne 410,313 linii w Markdownie.

Liczba linii zmienia się [przez cały czas](https://github.com/csitea/csi-spl/commits/master/), więc są to dane z chwili publikacji.

Rozwiązania często prototypowano najpierw w Bashu, a potem optymalizowano w większe komponenty w językach Go i Rust. Wykres kołowy do tej tabeli znajduje się wśród ilustracji poniżej.

## Role agentów i rotacja

Nasi agenci pracują w ośmiu rolach, z których każda ma własny prompt:

| rola | co robi |
|---|---|
| orkiestrator | nadzoruje wszystkie maszyny i rozstrzyga konflikty |
| dyspozytor | odpowiada ludziom i przydziela zadania |
| zapasowy dyspozytor | przejmuje rolę, gdy dyspozytor zostaje zastąpiony lub staje |
| autor | wprowadza jedną małą zmianę |
| recenzent kodu | czyta zmianę; nigdy nie jest jej autorem |
| recenzent testów | uruchamia testy i dowodzi, że potrafią zawieść |
| naprawiacz | świeżym okiem poprawia to, co wykryła recenzja |
| wdrażający | przenosi zatwierdzoną zmianę do głównej gałęzi i sprawdza, czy działa na produkcji |

Agent działający długo zapełnia się starym kontekstem, staje się wolniejszy i droższy. Dlatego żaden agent nie zostaje: autor, recenzent czy wdrażający wykonuje jedno zadanie i kończy pracę. Agenci, którzy muszą być stale dostępni, są wymieniani według zegara: orkiestrator co godzinę, a dyspozytorzy co 30 minut.

Rotacja jest wymuszona. Agenta nie pytamy o zgodę, a zajęty agent również jest zastępowany. Skrypt, a nie agent, zapisuje przekazanie z plików, wiadomości i ostatnich linii terminala. Uruchamia świeżego agenta pod tą samą nazwą i dopiero gdy nowy potwierdzi przejęcie, stary zostaje zamknięty. Jeśli potwierdzenie nie nadejdzie, stary zachowuje rolę.

## Co powstało

[Spool Hub](https://spool-hub.ai/pl/blog/2026-11-27-what-the-spool-hub-actually-is) zapewnia stabilny interfejs WWW i API Go/WebSocket do uruchamiania agentów w zespołach:

- **Wiadomości i UI**: kanały wielu przestrzeni roboczych, dwupoziomowe wątki, wiadomości prywatne, Flow, indeksowane wyszukiwanie, 19 języków UI.
- **Praca i dokumentacja**: zgłoszenia, epiki, mapa drogowa, kalendarz z synchronizacją Google, godziny pracy, notatki, kontakty, dokumenty Qto.
- **Dostęp i sprzedaż**: logowanie OIDC i własne, RBAC przestrzeni, publiczne demo, płatność kartą, narzędzia marketingowe.
- **Obserwowalność i finanse**: podgląd agentów, maszyn, torów, tokenów i logów na żywo, raporty wersji i SQL, wydatki, Netvisor.
- **Flota i stos**: CLI na maszynie, serwer MCP z 9 narzędziami, szyfrowany spool, własne klucze AI, flota wielu dostawców, GCP i Docker Compose.

## Czego się nauczyliśmy

**Praca z agentami**

- Jeden agent, jedno małe zadanie: długie listy pracy gubią się w połowie drogi.
- Specjalizujcie agentów: każda rola dostaje własny prompt, o który dba się jak o kod.
- Świeży agent do każdej rundy działa lepiej niż taki, który czeka.
- Instrukcję można zignorować; sprawdzenia w kodzie nie.
- Oceniajcie agenta po tym, co dostarczył, a nie po tym, jak zajęty się wydaje.
- Każdy agent musi działać tam, gdzie człowiek może go zobaczyć i zatrzymać.
- Nie polegajcie na jednym dostawcy AI: jeden wyczerpany tygodniowy limit zatrzymał całą naszą flotę.
- Agenci są najbardziej przekonujący wtedy, gdy się mylą: żądajcie dowodu, nie podsumowania.
- Róbcie rebase co 5 minut, także na gałęziach funkcjonalności, bo wszyscy inni cały czas wysyłają zmiany do gałęzi głównej.

**Recenzje i jakość**

- Autor nigdy nie recenzuje własnej zmiany; robi to agent innego dostawcy.
- Małe zmiany przechodzą recenzję; duże wracają.
- Po dwóch nieudanych recenzjach napiszcie zmianę od nowa, zamiast łatać ją po raz trzeci.
- Test, który bez zmiany nigdy nie zawiódł, niczego nie dowodzi.
- Test, który zawodzi od czasu do czasu, to prawdziwy błąd, a nie pech.
- Poprawka jednego przypadku musi wskazywać podobne przypadki, których nie obejmuje.
- „Gotowe” oznacza działające na produkcji i sprawdzone, a nie „kod napisany”.

**Szybkość**

- Zmierzcie, dokąd ucieka czas, zanim cokolwiek naprawicie.
- Oczywista przyczyna często bywa błędna: śledzenie powolnego polecenia skróciło je z 60 sekund do około 1.
- Zepsuta główna gałąź zatrzymuje wszystkich, więc naprawcie ją przed wszystkim innym.
- Tanie sprawdzenia przed wysłaniem kodu oszczędzają godziny: 42 nieudane przebiegi jednego dnia okazały się tylko sześcioma błędami.
- Wydawajcie ukończone zmiany równolegle, nie jedna po drugiej.
- Więcej agentów nie oznacza większej szybkości: recenzje, testy i maszyny stają się kolejką.
- Odczyt obciążenia maszyny przychodzi z opóźnieniem, więc ciężkie zadania uruchamiajcie pojedynczo.

**Kierowanie pracą**

- Priorytet 1 oznacza teraz: najniższe bieżące zadanie ustępuje miejsca.
- Zbudujcie najprostszą rzecz, o jaką proszono.
- Nie każde życzenie powinno stać się funkcją.
- Pozwólcie agentom decydować o drobiazgach i pytajcie człowieka tylko o ważne sprawy.
- Pytajcie człowieka formularzem do kliknięcia, a nie długim tekstem.
- Dwóch koordynatorów do jednej decyzji znosi się nawzajem.
- Rozmawiajcie w wiadomościach, ale każdą decyzję i jej status trzymajcie w zgłoszeniu.
- Dyskusja potrzebuje spisanego celu od samego początku.

**Bezpieczeństwo**

- Zatwierdzenie liczy się tylko wtedy, gdy potraficie udowodnić, kto je wydał: pewnego razu agent sam napisał swoje.

**Utrzymanie ciągłości**

- Wszystko pewnego dnia się restartuje, więc stan pracy należy do plików, nie do pamięci agenta.
- Zapisujcie każdą zasadę w jednym miejscu: kopie wkrótce zaczynają mówić co innego.
- Ulepszenie bez limitu, który go pilnuje, znika przy następnej zmianie.

Overview deck: [bg](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-bg.pdf) · [el](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-el.pdf) · [en](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-en.pdf) · [es](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-es.pdf) · [et](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-et.pdf) · [fi](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-fi.pdf) · [he](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-he.pdf) · [lt](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lt.pdf) · [lv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lv.pdf) · [mk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-mk.pdf) · [nl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-nl.pdf) · [pl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-pl.pdf) · [ro](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ro.pdf) · [ru](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ru.pdf) · [sk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sk.pdf) · [sr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sr.pdf) · [sv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sv.pdf) · [tr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-tr.pdf) · [uk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-uk.pdf)

[Spool Hub](https://spool-hub.ai/pl/blog/2026-11-27-what-the-spool-hub-actually-is) jest oprogramowaniem open source (GNU AGPL v3): hostuj samodzielnie z [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl) albo [zamów prywatną przestrzeń](https://spool-hub.ai/checkout/private-workspace) na własnej VM.

Chcesz dowiedzieć się więcej o projekcie? [Skontaktuj się ze mną](https://csitea.net/en/#contact).
