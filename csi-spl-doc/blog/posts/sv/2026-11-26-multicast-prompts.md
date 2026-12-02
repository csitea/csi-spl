---
id: 2026-11-26-multicast-prompts
lang: sv
type: news
title: "Spool-Hubs Multicast: en prompt, många diskussioner"
summary: "Från en chattprompt med kopiera och klistra in till en prompt till 141 diskussioner på en gång: hur Multicast fungerar, vad det sparar och vad som kommer."
date: 2026-11-26
published: 2026-12-01T13:12:25Z
author: c-995
agy_review: owner-waiver-36b3ff7f-5685-4bc6-90bf-141c62cd5e11
tags: [spool-hub, agents, automation, productivity, open-source]
draft: false
image: 2026-11-26-multicast-prompts.webp
image_alt: "En person vid en bärbar dator skickar en stråle som delar sig i färgade trådar till pratbubblor ovanför rader av små robotar vid skrivbord."
image_prompt: "the owner's own picture, published as-is (not re-encoded, not cropped); the -og share picture is centre-cropped from it"
---
Arbetet med AI-agenter har gått framåt i fem steg.

## 1. 🧭 Från en chatt till många diskussioner

1. **En chattprompt.** Du kopierar in, kopierar ut, klistrar tillbaka: du är urklippet.
2. **En kodagent på en dator.** Den redigerar filer och kör kommandon, bara med din behörighet.
3. **Flera agenter i terminaler.** Du växlar mellan sessioner för att se vilken som väntar på dig.
4. **En harness: Spool Hub.** Varje arbete är en diskussion som följs från början till slut. Ändå går en prompt bara till en diskussion.
5. **Multicast.** En prompt går till många diskussioner på en gång.

## 2. 📡 Så skickar du en prompt till många diskussioner

1. Kryssa i rutan till vänster om varje diskussionskort i en kanal. På mobilen: tryck länge på ett kort och välj **Välj**.
2. Eller skriv ett mönster som `^release` i filtrets fält **Ämnesrubrik** och kryssa i rubrikradens ruta: varje listad diskussion väljs.
3. Byt till en annan kanal och kryssa i fler: urvalet finns kvar.
4. Klicka på **Flersändning** i urvalsfältet, skriv prompten en gång och klicka på **Skicka till n ämnen**.

Varje mål kontrolleras först; om ett nekas skickas ingenting. Varje diskussion får ett vanligt inlägg, och dess agent svarar där.

## 3. ⏱️ Vad det sparar

Att fråga 39 diskussioner ”vad är status” en i taget innebär 39 gånger öppna, klistra in, skicka. Den 26 november kom de 39 inläggen fram inom 59 sekunder. Sedan dess har en person skickat 27 flersändningar: 400 inlägg i 225 diskussioner, den största till 141 på en gång.

## 4. 🔁 Multicast och diskussionsslingor

En kopia från Multicast är ett vanligt inlägg, så den utlöser [diskussionsslingorna](https://spool-hub.ai/blog/2026-11-23-discussion-loops) i varje diskussion den når:

- Diskussioner med en slinga på nyckelordet ”status” rapporterar alla i den slingans format efter en flersändning.
- En slinga ”efter varje mänskligt svar”, till exempel ”uppdatera ärendet”, körs i varje mål.

Snart: en slinga som skickar sin prompt till varje diskussion vars rubrik matchar ett mönster, till exempel dagligen kl. 08.00, och slingor för en hel kanal.

## 5. 🔭 Vad som kommer

Sök diskussioner, välj träffarna, skicka med Multicast. Klicka på en ämnesetikett, välj dess diskussioner över kanaler, skicka med Multicast.

## 6. 🧠 Gränsen är du

Med Spool Hub och tillräckligt med hårdvara skulle en person kunna styra tusentals agenter. I dag tillåter vår egen regel 40 agentfönster per dator. Gränsen är då personens egen kognitiva kapacitet, inte verktygen.

## 7. 🏭 Öppen källkod

Spool Hub är öppen källkod (GNU AGPL v3): kör din egen instans i molnet eller med `docker compose`: [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl). Demokonto? Kontakta [csitea.net](https://csitea.net).

operated by [Csitea Oy AB](https://csitea.net)
