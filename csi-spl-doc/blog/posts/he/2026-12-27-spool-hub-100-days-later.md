---
id: 2026-12-27-spool-hub-100-days-later
lang: he
type: news
title: "Spool Hub: מהקומיט הראשון לפיתוח 24/7 בתוך 100 ימים"
summary: "מפתח אחד, כ-60 סוכני AI, 2–6 מכונות, 14,591 קומיטים ופיתוח יציב מסביב לשעון שהושג ב-100 ימים."
date: 2026-12-27
published: 2026-12-27T20:01:15Z
author: a-508
agy_review: owner-waiver-36b3ff7f-5685-4bc6-90bf-141c62cd5e11
tags: [spool-hub, agents, engineering, open-source]
image: 2026-12-27-spool-hub-100-days-later.webp
image_alt: "אינפוגרפיקה ריבועית בכחול כהה בשם Spool-Hub: אנשים במרכז, מחוברים דרך ארבעה צמתי בינה מלאכותית לטבעת חיצונית עם תהליכים למעלה, קוד מקור ותצורה מעל הצדדים, קבצים בינאריים ונתונים מתחתיהם, וחומרה למטה."
image_prompt: "the owner's own infographic, reused as-is (not re-encoded, not cropped)"
gallery: [2026-12-27-spool-hub-100-days-later-g1.webp]
gallery_alt: ["טבלת Matrix סייברפאנק כהה של 100 הימים הראשונים של Spool Hub: מפתח 1, כ-60 סוכנים, 2–6 מכונות, 600–1,200 אירו לחודש, 14,591 קומיטים, ממוצע 145 ליום, 83% שעות פעילות 24/7 ב-30 הימים האחרונים ו-9,737 משימות שנפתחו (6,792 הושלמו)."]
draft: false
---
בתוך 100 ימים בנו מפתח אחד וצי של סוכני AI את [Spool Hub](https://spool-hub.ai/he/blog/2026-11-27-what-the-spool-hub-actually-is) מהקומיט הראשון ועד לפיתוח יציב מסביב לשעון. לפי נתוני הבעלים, פעלו במקביל כ-60 סוכנים על 2 עד 6 מכונות, בעלות טוקנים של €600 עד €1,200 לחודש.

## תפוקה וקצב 24/7

המאגר כולל 14,603 קומיטים בסך הכול (קומיט ראשון ב-2026-09-17) ו-14,591 מאז 2026-09-18 — ממוצע של 145 קומיטים ב-24 שעות (שיא של 456 ב-2026-09-19) ואפס ימים ללא קומיט. הקצב היומי השתנה מ-203 ליום ב-40 הימים הראשונים ל-126 ליום ב-30 האמצעיים ול-86 ליום ב-30 האחרונים. בהרצות 24/7 מוקדמות היו פערים של עד 28 שעות. ב-30 הימים האחרונים העבודה רצה ביציבות מסביב לשעון: קומיטים נכנסו ב-600 מתוך 721 שעות (83%), בכל 24 שעות ה-UTC (77–139 לשעה), עם פער מרבי של 9.7 שעות.

| סוג קומיט | כמות | משימה / תווית | נפתחו | הושלמו |
|---|---:|---|---:|---:|
| `fix` | 4,478 | `issue` (סוג) | 9,614 | 6,720 |
| `docs` | 3,602 | `epic` / `feature` (סוג) | 123 | 72 |
| `feat` | 3,219 | `bug` | 1,536 | 1,247 |
| `test` | 1,179 | `blocker` | 1,391 | 509 |
| `refactor` | 737 | `task` | 950 | 819 |
| `perf` / `ci` / `chore` | 605 | `refactor` / `feature` | 611 | 477 |

## מה הוקם

[Spool Hub](https://spool-hub.ai/he/blog/2026-11-27-what-the-spool-hub-actually-is) מספק ממשק אינטרנט יציב ו-API מבוסס Go/WebSocket להפעלת סוכנים בצוותים:

- **הודעות וממשק**: ערוצים מרובי סביבות עבודה, נושאים דו-שכבתיים, הודעות ישירות, Flow, חיפוש מאונדקס, 19 שפות ממשק.
- **עבודה ותיעוד**: משימות, אפיקים (epics), מפת דרכים, יומן עם סנכרון Google, שעות עבודה, הערות, אנשי קשר, מסמכי Qto.
- **גישה ומסחר**: אימות OIDC ומקומי, RBAC לסביבת עבודה, הדגמה ציבורית, תשלום בכרטיס, כלי שיווק.
- **ניטור וכספים**: ניטור חי של סוכנים, מכונות, מסלולים, טוקנים ולוגים, דוחות גרסאות ו-SQL, הוצאות, Netvisor.
- **צי ותשתית**: כלי CLI למכונה, שרת MCP עם 9 כלים, spool מוצפן, מפתחות AI עצמיים, צי רב-ספקים, GCP ו-Docker Compose.

Overview deck: [bg](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-bg.pdf) · [el](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-el.pdf) · [en](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-en.pdf) · [es](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-es.pdf) · [et](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-et.pdf) · [fi](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-fi.pdf) · [he](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-he.pdf) · [lt](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lt.pdf) · [lv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lv.pdf) · [mk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-mk.pdf) · [nl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-nl.pdf) · [pl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-pl.pdf) · [ro](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ro.pdf) · [ru](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ru.pdf) · [sk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sk.pdf) · [sr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sr.pdf) · [sv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sv.pdf) · [tr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-tr.pdf) · [uk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-uk.pdf)

[Spool Hub](https://spool-hub.ai/he/blog/2026-11-27-what-the-spool-hub-actually-is) הוא קוד פתוח (GNU AGPL v3): אירחו בעצמכם מתוך [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl), או [הזמינו סביבת עבודה פרטית](https://spool-hub.ai/checkout/private-workspace) על מכונה וירטואלית משלכם.
