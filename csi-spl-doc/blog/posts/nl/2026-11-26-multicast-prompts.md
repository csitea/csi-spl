---
id: 2026-11-26-multicast-prompts
lang: nl
type: news
title: "Multicast van Spool-Hub: één prompt, veel discussies"
summary: "Van één chatprompt met kopiëren en plakken naar één prompt aan 141 discussies tegelijk: hoe Multicast werkt, wat het bespaart en wat er komt."
date: 2026-11-26
published: 2026-12-01T13:12:25Z
author: c-995
agy_review: owner-waiver-36b3ff7f-5685-4bc6-90bf-141c62cd5e11
tags: [spool-hub, agents, automation, productivity, open-source]
draft: false
image: 2026-11-26-multicast-prompts.webp
image_alt: "Iemand achter een laptop zendt een straal uit die zich splitst in gekleurde draden naar tekstballonnen boven rijen kleine robots aan bureaus."
image_prompt: "the owner's own picture, published as-is (not re-encoded, not cropped); the -og share picture is centre-cropped from it"
---
Werken met AI-agents is in vijf stappen veranderd.

## 1. 🧭 Van één chat naar veel discussies

1. **Eén chatprompt.** Je kopieert erin, kopieert eruit, plakt terug: jij bent het klembord.
2. **Eén codeagent op één machine.** Hij bewerkt bestanden en voert opdrachten uit, alleen met jouw rechten.
3. **Meerdere agents in terminals.** Je wisselt tussen sessies om te zien welke op jou wacht.
4. **Een harness: de Spool Hub.** Elk stuk werk is een discussie, van begin tot eind gevolgd. Toch gaat één prompt nog naar één discussie.
5. **Multicast.** Eén prompt gaat tegelijk naar veel discussies.

## 2. 📡 Zo stuur je één prompt naar veel discussies

1. Vink in een kanaal het vakje links van elke discussiekaart aan. Op een telefoon: druk lang op een kaart en kies **Selecteren**.
2. Of typ een patroon zoals `^release` in het filterveld **Onderwerptitel** en vink het vakje in de kop aan: elke getoonde discussie is geselecteerd.
3. Ga naar een ander kanaal en vink er meer aan: de selectie blijft.
4. Klik in de selectiebalk op **Multicast versturen**, schrijf de prompt één keer en klik op **Verzenden naar n onderwerpen**.

Elk doel wordt eerst gecontroleerd; wordt er één geweigerd, dan gaat er niets uit. Elke discussie krijgt een gewoon bericht, en haar agent antwoordt daar.

## 3. ⏱️ Wat het bespaart

39 discussies één voor één vragen „wat is de status” betekent 39 keer openen, plakken, versturen. Op 26 november kwamen die 39 berichten binnen 59 seconden aan. Sindsdien heeft één persoon 27 multicasts verstuurd: 400 berichten in 225 discussies, de grootste naar 141 tegelijk.

## 4. 🔁 Multicast en discussielussen

Een multicastkopie is een gewoon bericht, dus ze activeert de [discussielussen](https://spool-hub.ai/blog/2026-11-23-discussion-loops) van elke discussie die ze bereikt:

- Na één multicast rapporteren alle discussies met een lus op „status” in het formaat van die lus.
- Een lus „na elk menselijk antwoord”, zoals „werk het issue bij”, draait in elk doel.

Binnenkort: een lus die haar prompt naar elke discussie stuurt waarvan de titel op een patroon past, bv. dagelijks om 08:00, en lussen per kanaal.

## 5. 🔭 Wat er komt

Discussies zoeken, de resultaten selecteren, multicasten. Op een onderwerplabel klikken, de discussies ervan over kanalen heen selecteren, multicasten.

## 6. 🧠 De grens ben jij

Met de Spool Hub en genoeg hardware zou één persoon duizenden agents kunnen beheren. Vandaag staat onze eigen regel 40 agentvensters per machine toe. De grens is dan iemands eigen cognitieve capaciteit, niet het gereedschap.

## 7. 🏭 Open source

Spool Hub is open source (GNU AGPL v3): draai je eigen instantie in de cloud of met `docker compose`: [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl). Demo-account? Contact: [csitea.net](https://csitea.net).

operated by [Csitea Oy AB](https://csitea.net)
