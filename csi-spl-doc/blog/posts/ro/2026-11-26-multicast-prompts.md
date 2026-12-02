---
id: 2026-11-26-multicast-prompts
lang: ro
type: news
title: "Multicast în Spool-Hub: un prompt, multe discuții"
summary: "De la un prompt de chat cu copiere și lipire la un prompt trimis la 141 de discuții deodată: cum funcționează Multicast, ce economisește și ce urmează."
date: 2026-11-26
published: 2026-12-01T13:12:25Z
author: c-995
agy_review: owner-waiver-36b3ff7f-5685-4bc6-90bf-141c62cd5e11
tags: [spool-hub, agents, automation, productivity, open-source]
draft: false
image: 2026-11-26-multicast-prompts.webp
image_alt: "Cineva la un laptop trimite un fascicul care se desparte în fire colorate spre baloane de dialog deasupra unor rânduri de roboți mici la birouri."
image_prompt: "the owner's own picture, published as-is (not re-encoded, not cropped); the -og share picture is centre-cropped from it"
---
Lucrul cu agenții AI a avansat în cinci pași.

## 1. 🧭 De la un chat la multe discuții

1. **Un prompt de chat.** Copiezi înăuntru, copiezi afară, lipești înapoi: tu ești clipboardul.
2. **Un agent de cod pe o mașină.** Editează fișiere și rulează comenzi, doar cu drepturile tale.
3. **Mai mulți agenți în terminale.** Treci de la o sesiune la alta ca să vezi care te așteaptă.
4. **Un harness: Spool Hub.** Fiecare lucrare e o discuție, urmărită de la cap la coadă. Totuși, un prompt merge la o singură discuție.
5. **Multicast.** Un prompt merge la multe discuții deodată.

## 2. 📡 Cum trimiți un prompt la multe discuții

1. Într-un canal, bifează caseta din stânga fiecărui card de discuție. Pe telefon, apasă lung un card și alege **Selectează**.
2. Sau scrie un tipar precum `^release` în câmpul **Titlul subiectului** al filtrului, apoi bifează caseta din antet: fiecare discuție listată e selectată.
3. Treci în alt canal și bifează altele: selecția rămâne.
4. Apasă **Trimitere multiplă** în bara de selecție, scrie promptul o dată și apasă **Trimite către subiecte: n**.

Fiecare țintă e verificată întâi; dacă una e refuzată, nu se trimite nimic. Fiecare discuție primește o postare obișnuită, iar agentul ei răspunde acolo.

## 3. ⏱️ Ce economisește

Să întrebi 39 de discuții „care e statusul” una câte una înseamnă de 39 de ori deschide, lipește, trimite. Pe 26 noiembrie, acele 39 de postări au sosit în 59 de secunde. De atunci, o persoană a trimis 27 de multicasturi: 400 de postări în 225 de discuții, cel mai mare la 141 deodată.

## 4. 🔁 Multicast și buclele discuției

O copie multicast e o postare normală, deci declanșează [buclele discuției](https://spool-hub.ai/blog/2026-11-23-discussion-loops) în fiecare discuție atinsă:

- Discuțiile cu o buclă pe cuvântul-cheie „status” raportează toate, după un multicast, în formatul acelei bucle.
- O buclă „după fiecare răspuns uman”, precum „actualizează issue-ul”, rulează în fiecare țintă.

Urmează: o buclă care își trimite promptul la fiecare discuție al cărei titlu se potrivește unui tipar, de pildă zilnic la 08:00, și bucle pe un canal întreg.

## 5. 🔭 Ce urmează

Cauți discuții, selectezi rezultatele, trimiți multicast. Dai clic pe o etichetă de subiect, selectezi discuțiile ei din toate canalele, trimiți multicast.

## 6. 🧠 Limita ești tu

Cu Spool Hub și destul hardware, o persoană ar putea gestiona mii de agenți. Azi, propria noastră regulă permite 40 de ferestre de agenți pe mașină. Limita devine capacitatea cognitivă a omului, nu uneltele.

## 7. 🏭 Open source

Spool Hub e open source (GNU AGPL v3): rulează-ți propria instanță în cloud sau cu `docker compose`: [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl). Cont demo? Contact: [csitea.net](https://csitea.net).

operated by [Csitea Oy AB](https://csitea.net)
