# Calendar

> Generated from qto doc `a8263626-3020-4c6e-9dd3-74238d4f7adc`; edit it there. Workspace `system`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

The **Calendar** section in the left rail opens one sheet: the left rail stays,
and the channel, topic and thread panes close, as in Issues. The sheet has two
columns.

<a id="ws-doc-810e2c95-70c9-4e45-b1ff-67090a39d824"></a>
## The year strip

The left column holds 36 small months: the previous year, this year and the
next year, one under the other. It opens on the month you are looking at, and
scrolling stops at the ends of the three years. Drag the bar on its right
edge (or focus it and use the arrow keys) to make the column wider or
narrower; Calendar remembers its own width, also after you sign out and in
(see [Interface overview §6.3](./interface-overview.md#63-widths-are-kept-per-section)).

- A **dot** under a day means the day has events or issue deadlines you can see.
- A **tinted** day is an official day of your workspace's region. A workspace
  has no region until one is set, so a new workspace shows no tints.
- **Click a day** to show that day in the main view.
- With the keyboard, the strip is one stop: the arrow keys move between days,
  Home and End go to the start and end of the week, and Enter or Space picks.

Dates are written `YYYY-MM-DD` in every language.

<a id="ws-doc-cc396815-3d86-43f4-a343-4513bd98050e"></a>
## The main view

On a desktop the main view has no header bar. A narrow strip of tabs at its
left edge holds:

- the views **Day**, **3 days**, **Week** and **Month**: each opens on the
  period that holds today. **3 days** shows yesterday, today and tomorrow; a
  day you click in the year strip becomes its middle day. In **Month**, a
  day's number opens that day in Day.
- **Hours**, which shows or hides the hours panel on the right;
- **Today**, the previous and next buttons and the shown dates; in **Day**
  the date stands out in the colours of an open discussion's title;
- the **⋯** menu (the trash) at the bottom, and the close button at the top.

The round **+** at the grid's bottom right adds an event. The time grid shows
8 hours at once and opens on 09:00; scroll for the rest of the day. Each event
is tinted in its colour with its title first, so a 30-minute event still reads.

The shown day and view are kept in the address (`/calendar?d=YYYY-MM-DD`, plus
`&v=day`, `&v=3day` or `&v=month`), so a link or a reload opens the same view.

Events are **public** by default: everyone who can open the workspace sees
them. Only the event's owner can make an event **private**.

On a phone, in **Day**, the day's name at the top and its Back button sit in
the same coloured box as an open discussion's title; a tap on the name still
opens the month picker. In **Month**, the chosen day's name over its events
is that box too, across the screen. Week, the month's name and Year keep
their plain titles.

<a id="ws-doc-bc7ebf91-bb60-4dc2-9614-723fe1e74d21"></a>
## Imported from Outlook

A member's Outlook calendar can be copied into their spool-hub calendar
(spec 180). Each meeting arrives as a **private** event that only that member
sees. It is shown in every workspace through My calendar, and it also goes to
their connected Google Calendar. Its description says "Imported from Outlook".
These events are read only: change them in Outlook, and the next import
brings the change. A meeting that is moved or cancelled in Outlook is moved
or removed here. Nothing is ever written back to Outlook. On a box set up for
it, the import runs by itself every 30 minutes from 06:30 to 20:30 Finnish
time (Europe/Helsinki), Monday to Friday (`do_spl_calendar_outlook_tick`);
an operator can also run it with `do_spl_calendar_import_outlook`. It is off
until `SPOOL_HUB_CALENDAR_OUTLOOK_IMPORT_ENABLED` is switched on.
