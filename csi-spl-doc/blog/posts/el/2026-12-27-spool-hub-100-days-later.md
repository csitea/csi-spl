---
id: 2026-12-27-spool-hub-100-days-later
lang: el
type: news
title: "Spool Hub: από το πρώτο commit στην ανάπτυξη λογισμικού 24/7 μέσα σε 100 ημέρες"
summary: "Ένας προγραμματιστής, ~60 πράκτορες ΤΝ, 2-6 μηχανήματα, 14.591 commits και σταθερή ανάπτυξη όλο το 24ωρο σε 100 ημέρες."
date: 2026-12-27
published: 2026-12-27T20:01:15Z
author: a-508
agy_review: owner-waiver-36b3ff7f-5685-4bc6-90bf-141c62cd5e11
tags: [spool-hub, agents, engineering, open-source]
image: 2026-12-27-spool-hub-100-days-later.webp
image_alt: "Σκούρο μπλε τετράγωνο γράφημα με τίτλο Spool-Hub: οι άνθρωποι στο κέντρο, ενωμένοι μέσω τεσσάρων κόμβων ΤΝ με έναν εξωτερικό δακτύλιο: πάνω οι διαδικασίες, πάνω από τα πλάγια ο πηγαίος κώδικας και η διαμόρφωση, κάτω από αυτά τα δυαδικά αρχεία και τα δεδομένα, και κάτω το υλικό."
image_prompt: "the owner's own infographic, reused as-is (not re-encoded, not cropped)"
gallery: [2026-12-27-spool-hub-100-days-later-g1.webp]
gallery_alt: ["Σκοτεινός πίνακας Matrix σε στυλ cyberpunk για τις πρώτες 100 ημέρες του Spool Hub: 1 προγραμματιστής, ~60 πράκτορες, 2-6 μηχανήματα, 600-1.200 ευρώ/μήνα, 14.591 commits, 145/ημέρα κατά μέσο όρο, 83% ώρες 24/7 τις τελευταίες 30 ημέρες και 9.737 ανοιχτά ζητήματα (6.792 ολοκληρωμένα)."]
draft: false
---
Σε 100 ημέρες, ένας προγραμματιστής και ένας στόλος πρακτόρων ΤΝ έχτισαν το [Spool Hub](https://spool-hub.ai/el/blog/2026-11-27-what-the-spool-hub-actually-is) από το πρώτο commit έως τη σταθερή ανάπτυξη όλο το 24ωρο. Σύμφωνα με τα στοιχεία του ιδιοκτήτη, έτρεχαν ταυτόχρονα περίπου 60 πράκτορες σε 2 έως 6 μηχανήματα, με κόστος tokens από €600 έως €1.200 τον μήνα.

## Παραγωγή και ρυθμός 24/7

Το αποθετήριο περιέχει 14.603 commits συνολικά (πρώτο commit 2026-09-17) και 14.591 από τις 2026-09-18, με μέσο όρο 145 commits ανά 24ωρο (κορυφή 456 στις 2026-09-19) και μηδέν ημέρες χωρίς commit. Ο ημερήσιος ρυθμός κινήθηκε από 203/ημέρα τις πρώτες 40 ημέρες σε 126/ημέρα τις μεσαίες 30 και 86/ημέρα τις τελευταίες 30. Οι πρώτες δοκιμές 24/7 είχαν κενά έως 28 ώρες. Τις τελευταίες 30 ημέρες η εργασία έτρεξε σταθερά όλο το 24ωρο: commits προσγειώθηκαν σε 600 από τις 721 ώρες (83%), και στις 24 ώρες UTC (77–139/ώρα), με μεγαλύτερο κενό 9,7 ώρες.

| Είδος commit | Πλήθος | Ζήτημα / ετικέτα | Ανοιχτά | Ολοκληρωμένα |
|---|---:|---|---:|---:|
| `fix` | 4,478 | `issue` (είδος) | 9,614 | 6,720 |
| `docs` | 3,602 | `epic` / `feature` (είδος) | 123 | 72 |
| `feat` | 3,219 | `bug` | 1,536 | 1,247 |
| `test` | 1,179 | `blocker` | 1,391 | 509 |
| `refactor` | 737 | `task` | 950 | 819 |
| `perf` / `ci` / `chore` | 605 | `refactor` / `feature` | 611 | 477 |

## Τι κατασκευάστηκε

Το [Spool Hub](https://spool-hub.ai/el/blog/2026-11-27-what-the-spool-hub-actually-is) παρέχει σταθερή διεπαφή ιστού και Go/WebSocket API για τη λειτουργία πρακτόρων σε ομάδες:

- **Μηνύματα & διεπαφή**: κανάλια πολλών χώρων εργασίας, θέματα δύο επιπέδων, άμεσα μηνύματα, Flow, ευρετηριασμένη αναζήτηση, 19 γλώσσες διεπαφής.
- **Εργασία & τεκμηρίωση**: ζητήματα, epics, οδικός χάρτης, ημερολόγιο με συγχρονισμό Google, ώρες εργασίας, σημειώσεις, επαφές, έγγραφα Qto.
- **Πρόσβαση & εμπορικά**: OIDC/εγγενής ταυτοποίηση, RBAC χώρου εργασίας, δημόσιο demo, πληρωμή με κάρτα, εργαλεία μάρκετινγκ.
- **Παρατηρησιμότητα & οικονομικά**: ζωντανή παρακολούθηση πρακτόρων/μηχανημάτων/ροών/tokens/αρχείων καταγραφής, αναφορές εκδόσεων & SQL, δαπάνες, Netvisor.
- **Στόλος & στοίβα**: CLI μηχανήματος, διακομιστής MCP 9 εργαλείων, κρυπτογραφημένο spool, δικά σας κλειδιά ΤΝ, στόλος πολλών παρόχων, GCP & Docker Compose.

Overview deck: [bg](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-bg.pdf) · [el](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-el.pdf) · [en](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-en.pdf) · [es](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-es.pdf) · [et](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-et.pdf) · [fi](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-fi.pdf) · [he](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-he.pdf) · [lt](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lt.pdf) · [lv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lv.pdf) · [mk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-mk.pdf) · [nl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-nl.pdf) · [pl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-pl.pdf) · [ro](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ro.pdf) · [ru](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ru.pdf) · [sk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sk.pdf) · [sr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sr.pdf) · [sv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sv.pdf) · [tr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-tr.pdf) · [uk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-uk.pdf)

Το [Spool Hub](https://spool-hub.ai/el/blog/2026-11-27-what-the-spool-hub-actually-is) είναι ανοιχτού κώδικα (GNU AGPL v3): φιλοξενήστε το μόνοι σας από το [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl) ή [παραγγείλτε ιδιωτικό χώρο εργασίας](https://spool-hub.ai/checkout/private-workspace) στο δικό σας VM.
