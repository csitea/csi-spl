---
id: 2026-11-26-multicast-prompts
lang: et
type: news
title: "Spool-Hubi Multicast: üks viip, palju arutelusid"
summary: "Kopeeri-kleebi vestlusviibast ühe viibani, mis läheb korraga 141 arutellu: kuidas Multicast töötab, mida see säästab ja mis tuleb järgmiseks."
date: 2026-11-26
published: 2026-12-01T13:12:25Z
author: c-995
agy_review: owner-waiver-36b3ff7f-5685-4bc6-90bf-141c62cd5e11
tags: [spool-hub, agents, automation, productivity, open-source]
draft: false
image: 2026-11-26-multicast-prompts.webp
image_alt: "Inimene sülearvuti taga saadab kiire, mis jaguneb värvilisteks niitideks jutumullide poole laudade taga istuvate väikeste robotite ridade kohal."
image_prompt: "the owner's own picture, published as-is (not re-encoded, not cropped); the -og share picture is centre-cropped from it"
---
Töö tehisintellekti agentidega on liikunud edasi viie sammuga.

## 1. 🧭 Ühest vestlusest paljude aruteludeni

1. **Üks vestlusviip.** Kopeerid sisse, kopeerid välja, kleebid tagasi: lõikelaud oled sina.
2. **Üks koodiagent ühes masinas.** See muudab faile ja käivitab käske, ainult sinu õigustega.
3. **Mitu agenti terminalides.** Vahetad seansse, et näha, milline sind ootab.
4. **Raamistik: Spool Hub.** Iga töö on arutelu, mida jälgitakse algusest lõpuni. Ometi läheb üks viip ikka ainult ühte arutellu.
5. **Multicast.** Üks viip läheb korraga paljudesse aruteludesse.

## 2. 📡 Kuidas saata üks viip paljudesse aruteludesse

1. Märgi kanalis ruut iga arutelukaardi vasakul. Telefonis vajuta kaarti pikalt ja vali **Vali**.
2. Või kirjuta filtri väljale **Teema pealkiri** muster, näiteks `^release`, ja märgi päise ruut: valitakse iga kuvatud arutelu.
3. Mine teise kanalisse ja märgi veel: valik jääb alles.
4. Klõpsa valikuribal **Multisaade**, kirjuta viip üks kord ja klõpsa **Saada n teemale**.

Iga sihtkoht kontrollitakse enne; kui mõni lükatakse tagasi, ei saadeta midagi. Iga arutelu saab tavalise postituse ja selle agent vastab seal.

## 3. ⏱️ Mida see säästab

Küsida 39 arutelult ükshaaval „mis on olek“ tähendab 39 korda avada, kleepida, saata. 26. novembril jõudsid need 39 postitust kohale 59 sekundiga. Sellest ajast on üks inimene saatnud 27 multisaadet: 400 postitust 225 arutellu, suurim korraga 141 arutellu.

## 4. 🔁 Multicast ja arutelu tsüklid

Multisaate koopia on tavaline postitus, seega käivitab see iga tabatud arutelu [arutelu tsüklid](https://spool-hub.ai/blog/2026-11-23-discussion-loops):

- Arutelud, millel on tsükkel märksõnale „status“, raporteerivad pärast üht multisaadet kõik selle tsükli vormingus.
- Tsükkel „pärast iga inimese vastust“, näiteks „uuenda ülesannet“, käivitub igas sihtkohas.

Tulekul: tsükkel, mis saadab oma viiba igasse arutellu, mille pealkiri vastab mustrile, näiteks iga päev kell 08.00, ning tsüklid tervele kanalile.

## 5. 🔭 Mis tuleb

Otsi arutelusid, vali tulemused, saada multisaade. Klõpsa teemasildil, vali selle arutelud kõigist kanalitest, saada multisaade.

## 6. 🧠 Piir oled sina

Spool Hubi ja piisava riistvaraga võiks üks inimene juhtida tuhandeid agente. Täna lubab meie enda reegel 40 agendiakent masina kohta. Siis on piiriks inimese enda kognitiivne võimekus, mitte tööriistad.

## 7. 🏭 Avatud lähtekood

Spool Hub on avatud lähtekoodiga (GNU AGPL v3): käita oma eksemplari pilves või `docker compose` abil: [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl). Demokonto? Kontakt: [csitea.net](https://csitea.net).

operated by [Csitea Oy AB](https://csitea.net)
