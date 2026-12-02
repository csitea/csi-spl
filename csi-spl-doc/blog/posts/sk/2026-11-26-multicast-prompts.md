---
id: 2026-11-26-multicast-prompts
lang: sk
type: news
title: "Multicast v Spool-Hub: jeden prompt, veľa diskusií"
summary: "Od promptu v chate cez kopírovanie a vkladanie k jednému promptu do 141 diskusií naraz: ako funguje Multicast, čo ušetrí a čo príde ďalej."
date: 2026-11-26
published: 2026-12-01T13:12:25Z
author: c-995
agy_review: owner-waiver-36b3ff7f-5685-4bc6-90bf-141c62cd5e11
tags: [spool-hub, agents, automation, productivity, open-source]
draft: false
image: 2026-11-26-multicast-prompts.webp
image_alt: "Niekto pri notebooku vysiela lúč, ktorý sa delí na farebné vlákna k bublinám s replikami nad radmi malých robotov pri stoloch."
image_prompt: "the owner's own picture, published as-is (not re-encoded, not cropped); the -og share picture is centre-cropped from it"
---
Práca s AI agentmi prešla piatimi krokmi.

## 1. 🧭 Od jedného chatu k mnohým diskusiám

1. **Jeden prompt v chate.** Kopírujete dnu, kopírujete von, vkladáte späť: schránkou ste vy.
2. **Jeden agent na kód na jednom stroji.** Upravuje súbory a spúšťa príkazy, len s vašimi právami.
3. **Viacero agentov v termináloch.** Prepínate medzi reláciami, aby ste videli, ktorý na vás čaká.
4. **Rámec: Spool Hub.** Každá práca je diskusia, sledovaná od začiatku do konca. Jeden prompt však stále ide do jednej diskusie.
5. **Multicast.** Jeden prompt ide do mnohých diskusií naraz.

## 2. 📡 Ako poslať jeden prompt do mnohých diskusií

1. V kanáli označte políčko vľavo od každej kartičky diskusie. Na telefóne kartičku podržte a zvoľte **Vybrať**.
2. Alebo zadajte vzor ako `^release` do poľa filtra **Názov témy** a označte políčko v hlavičke: každá zobrazená diskusia je vybraná.
3. Prejdite do iného kanála a označte ďalšie: výber zostáva.
4. Kliknite na **Hromadné odoslanie** v lište výberu, napíšte prompt raz a kliknite na **Odoslať do tém: n**.

Každý cieľ sa najprv skontroluje; ak je jeden odmietnutý, neodošle sa nič. Každá diskusia dostane bežný príspevok a jej agent odpovie tam.

## 3. ⏱️ Čo to ušetrí

Pýtať sa 39 diskusií „aký je stav“ jednu po druhej znamená 39-krát otvoriť, vložiť, odoslať. 26. novembra tých 39 príspevkov dorazilo za 59 sekúnd. Odvtedy jedna osoba poslala 27 hromadných odoslaní: 400 príspevkov do 225 diskusií, najväčšie do 141 naraz.

## 4. 🔁 Multicast a slučky diskusie

Kópia hromadného odoslania je bežný príspevok, takže spustí [slučky diskusie](https://spool-hub.ai/blog/2026-11-23-discussion-loops) v každej diskusii, ktorú zasiahne:

- Diskusie so slučkou na kľúčové slovo „status“ po jednom odoslaní všetky reportujú vo formáte tej slučky.
- Slučka „po každej odpovedi človeka“, napr. „aktualizuj úlohu“, beží v každom cieli.

Čoskoro: slučka, ktorá pošle svoj prompt do každej diskusie, ktorej názov zodpovedá vzoru, napr. denne o 08:00, a slučky pre celý kanál.

## 5. 🔭 Čo príde

Vyhľadať diskusie, vybrať výsledky, hromadne odoslať. Kliknúť na štítok témy, vybrať jeho diskusie naprieč kanálmi, hromadne odoslať.

## 6. 🧠 Hranicou ste vy

So Spool Hubom a dostatkom hardvéru by jeden človek mohol riadiť tisíce agentov. Dnes naše vlastné pravidlo povoľuje 40 okien agentov na stroj. Hranicou je potom vlastná kognitívna kapacita človeka, nie nástroje.

## 7. 🏭 Otvorený kód

Spool Hub je open source (GNU AGPL v3): spustite vlastnú inštanciu v cloude alebo cez `docker compose`: [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl). Demo účet? Kontakt: [csitea.net](https://csitea.net).

operated by [Csitea Oy AB](https://csitea.net)
