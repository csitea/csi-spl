-- 0408_human_pane_arrangement.sql — where the topic pane (pane 3) sits on a
-- desktop by default: beside the middle pane or below it (SPL-8708, spec 078
-- section 3.6). Forward-only. humans is hub-wide and outside row level
-- security, like the other layout choices (0070, 0072, 0077, 0120, 0193); a
-- per-tenant override rides tenant_memberships.settings (0078) under the
-- same key.
--
-- Owner HUM-10, t1 5cf02e4f: "it shold be possible to arrange the second and
-- third panes in all ofthe views , not only by a vertical split , but also by
-- a horizontal split , the same way Microsoft Outlook does it"; "the default
-- setting should be settable in the personal settings".
--
-- NULL = never picked: the WUI applies the default ('side').
-- pane_arrangement 'side'    : pane 3 right of pane 2 (today's layout)
--                  'stacked' : pane 3 below pane 2 (Outlook's reading pane "Bottom")
ALTER TABLE humans
    ADD COLUMN IF NOT EXISTS pane_arrangement text NULL;

ALTER TABLE humans DROP CONSTRAINT IF EXISTS humans_pane_arrangement_check;
ALTER TABLE humans ADD CONSTRAINT humans_pane_arrangement_check
    CHECK (pane_arrangement IS NULL OR pane_arrangement IN ('side','stacked'));
