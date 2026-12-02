---
id: 2026-11-26-multicast-prompts
lang: pl
type: news
title: "Multicast w Spool-Hub: jeden prompt, wiele dyskusji"
summary: "Od promptu w czacie metodą kopiuj-wklej do jednego promptu wysłanego do 141 dyskusji naraz: jak działa Multicast, co oszczędza i co nadchodzi."
date: 2026-11-26
published: 2026-12-01T13:12:25Z
author: c-995
agy_review: owner-waiver-36b3ff7f-5685-4bc6-90bf-141c62cd5e11
tags: [spool-hub, agents, automation, productivity, open-source]
draft: false
image: 2026-11-26-multicast-prompts.webp
image_alt: "Ktoś przy laptopie wysyła wiązkę, która rozdziela się na kolorowe nici biegnące do dymków nad rzędami małych robotów przy biurkach."
image_prompt: "the owner's own picture, published as-is (not re-encoded, not cropped); the -og share picture is centre-cropped from it"
---
Praca z agentami AI przeszła pięć etapów.

## 1. 🧭 Od jednego czatu do wielu dyskusji

1. **Jeden prompt w czacie.** Kopiujesz do środka, kopiujesz na zewnątrz, wklejasz z powrotem: to ty jesteś schowkiem.
2. **Jeden agent kodujący na jednej maszynie.** Edytuje pliki i uruchamia polecenia, tylko z twoimi uprawnieniami.
3. **Kilku agentów w terminalach.** Przełączasz się między sesjami, żeby zobaczyć, który na ciebie czeka.
4. **Uprząż: Spool Hub.** Każda praca to dyskusja, śledzona od początku do końca. Wciąż jednak jeden prompt trafia do jednej dyskusji.
5. **Multicast.** Jeden prompt trafia do wielu dyskusji naraz.

## 2. 📡 Jak wysłać jeden prompt do wielu dyskusji

1. Na kanale zaznacz pole po lewej stronie każdej karty dyskusji. Na telefonie przytrzymaj kartę i wybierz **Zaznacz**.
2. Albo wpisz wzorzec, np. `^release`, w pole filtra **Tytuł tematu** i zaznacz pole w nagłówku: każda wyświetlona dyskusja zostaje zaznaczona.
3. Przejdź na inny kanał i zaznacz kolejne: wybór zostaje.
4. Kliknij **Wysyłka grupowa** na pasku wyboru, napisz prompt raz i kliknij **Wyślij do tematów: n**.

Najpierw sprawdzany jest każdy cel; jeśli choć jeden zostanie odrzucony, nic nie jest wysyłane. Każda dyskusja dostaje zwykły wpis, a jej agent odpowiada w niej.

## 3. ⏱️ Co to oszczędza

Pytanie 39 dyskusji po kolei „jaki jest status” to 39 razy otwórz, wklej, wyślij. 26 listopada te 39 wpisów dotarło w ciągu 59 sekund. Od tamtej pory jedna osoba wysłała 27 multicastów: 400 wpisów do 225 dyskusji, największy do 141 naraz.

## 4. 🔁 Multicast i pętle dyskusji

Kopia z multicastu to zwykły wpis, więc uruchamia [pętle dyskusji](https://spool-hub.ai/blog/2026-11-23-discussion-loops) w każdej dyskusji, do której trafi:

- Dyskusje z pętlą na słowo kluczowe „status” po jednym multicaście raportują wszystkie w formacie tej pętli.
- Pętla „po każdej odpowiedzi człowieka”, np. „zaktualizuj zgłoszenie”, działa w każdym celu.

Wkrótce: pętla wysyłająca swój prompt do każdej dyskusji, której tytuł pasuje do wzorca, np. codziennie o 08:00, oraz pętle dla całego kanału.

## 5. 🔭 Co nadchodzi

Wyszukaj dyskusje, zaznacz wyniki, wyślij multicast. Kliknij etykietę tematu, zaznacz jej dyskusje we wszystkich kanałach, wyślij multicast.

## 6. 🧠 Granicą jesteś ty

Ze Spool Hubem i wystarczającym sprzętem jedna osoba mogłaby zarządzać tysiącami agentów. Dziś nasza własna reguła pozwala na 40 okien agentów na maszynę. Granicą jest wtedy własna wydolność poznawcza człowieka, nie narzędzia.

## 7. 🏭 Open source

Spool Hub to open source (GNU AGPL v3): uruchom własną instancję w chmurze albo przez `docker compose`: [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl). Konto demo? Kontakt: [csitea.net](https://csitea.net).

operated by [Csitea Oy AB](https://csitea.net)
