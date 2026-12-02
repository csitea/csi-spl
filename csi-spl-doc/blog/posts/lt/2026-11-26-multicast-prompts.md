---
id: 2026-11-26-multicast-prompts
lang: lt
type: news
title: "Spool-Hub Multicast: vienas raginimas, daug diskusijų"
summary: "Nuo pokalbio raginimo kopijuojant ir įklijuojant iki vieno raginimo 141 diskusijai iškart: kaip veikia Multicast, ką jis sutaupo ir kas laukia."
date: 2026-11-26
published: 2026-12-01T13:12:25Z
author: c-995
agy_review: owner-waiver-36b3ff7f-5685-4bc6-90bf-141c62cd5e11
tags: [spool-hub, agents, automation, productivity, open-source]
draft: false
image: 2026-11-26-multicast-prompts.webp
image_alt: "Žmogus prie nešiojamojo kompiuterio siunčia spindulį, kuris skyla į spalvotas gijas link kalbos debesėlių virš mažų robotų prie stalų eilių."
image_prompt: "the owner's own picture, published as-is (not re-encoded, not cropped); the -og share picture is centre-cropped from it"
---
Darbas su DI agentais pažengė penkiais žingsniais.

## 1. 🧭 Nuo vieno pokalbio iki daugybės diskusijų

1. **Vienas pokalbio raginimas.** Kopijuojate į vidų, kopijuojate lauk, įklijuojate atgal: iškarpinė esate jūs.
2. **Vienas kodo agentas viename kompiuteryje.** Jis redaguoja failus ir vykdo komandas tik su jūsų teisėmis.
3. **Keli agentai terminaluose.** Perjunginėjate sesijas, kad pamatytumėte, kuris jūsų laukia.
4. **Karkasas: Spool Hub.** Kiekvienas darbas yra diskusija, sekama nuo pradžios iki galo. Vis dėlto vienas raginimas keliauja tik į vieną diskusiją.
5. **Multicast.** Vienas raginimas keliauja į daug diskusijų iškart.

## 2. 📡 Kaip nusiųsti vieną raginimą į daug diskusijų

1. Kanale pažymėkite langelį kiekvienos diskusijos kortelės kairėje. Telefone ilgai spauskite kortelę ir pasirinkite **Pasirinkti**.
2. Arba filtro lauke **Temos pavadinimas** įveskite šabloną, pvz., `^release`, ir pažymėkite antraštės langelį: pasirenkama kiekviena rodoma diskusija.
3. Pereikite į kitą kanalą ir pažymėkite daugiau: pasirinkimas išlieka.
4. Pasirinkimo juostoje spustelėkite **Daugiaadresis perdavimas**, vieną kartą parašykite raginimą ir spustelėkite **Siųsti į temas: n**.

Pirmiausia tikrinamas kiekvienas tikslas; jei bent vienas atmetamas, nieko neišsiunčiama. Kiekviena diskusija gauna įprastą įrašą, ir jos agentas atsako ten.

## 3. ⏱️ Ką tai sutaupo

Paklausti 39 diskusijų „kokia būsena“ po vieną reiškia 39 kartus atidaryti, įklijuoti, išsiųsti. Lapkričio 26 d. tie 39 įrašai atkeliavo per 59 sekundes. Nuo tada vienas žmogus išsiuntė 27 daugiaadresius siuntimus: 400 įrašų į 225 diskusijas, didžiausią į 141 iškart.

## 4. 🔁 Multicast ir diskusijos ciklai

Daugiaadresio siuntimo kopija yra įprastas įrašas, todėl ji paleidžia kiekvienos pasiektos diskusijos [diskusijos ciklus](https://spool-hub.ai/blog/2026-11-23-discussion-loops):

- Diskusijos su ciklu raktažodžiui „status“ po vieno siuntimo visos praneša to ciklo formatu.
- Ciklas „po kiekvieno žmogaus atsakymo“, pvz., „atnaujink užduotį“, vykdomas kiekviename tiksle.

Netrukus: ciklas, siunčiantis savo raginimą kiekvienai diskusijai, kurios pavadinimas atitinka šabloną, pvz., kasdien 08:00, ir ciklai visam kanalui.

## 5. 🔭 Kas laukia

Ieškoti diskusijų, pasirinkti rezultatus, išsiųsti visiems. Spustelėti temos žymą, pasirinkti jos diskusijas visuose kanaluose, išsiųsti visiems.

## 6. 🧠 Riba esate jūs

Su Spool Hub ir pakankama įranga vienas žmogus galėtų valdyti tūkstančius agentų. Šiandien mūsų pačių taisyklė leidžia 40 agentų langų viename kompiuteryje. Tada riba yra paties žmogaus kognityviniai gebėjimai, o ne įrankiai.

## 7. 🏭 Atvirasis kodas

Spool Hub yra atvirojo kodo (GNU AGPL v3): paleiskite savo egzempliorių debesyje arba per `docker compose`: [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl). Demonstracinė paskyra? Kontaktai: [csitea.net](https://csitea.net).

operated by [Csitea Oy AB](https://csitea.net)
