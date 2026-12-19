-- 0404_human_rail_order_views.sql - the left rail gets one more entry,
-- Views (spec 209 sections 2 and 9, row R1; SPL-8625; owner HUM-10, t1
-- 3d9033fa), reorderable like the other fifteen (SPL-979, spec 023 3.8).
-- Forward-only. Widens the 0268 check (the 0268 pattern); does not rewrite
-- that file. Every stored order stays valid: the six, seven, nine, ten,
-- eleven, the twelve with 'hours' (0151), the twelve with 'monitoring'
-- (0198), the thirteen with 'reporting' (0209), the fourteen with 'notes'
-- (0224) and the fifteen with 'expenses' (0268). A new order holds the
-- fifteen plus 'views'; the WUI draws an older one with Views after
-- Channels (spec 209 section 2, row W1). Views is admitted only in a full
-- sixteen, never added to an older set (the 0268 reading).
--
-- Runs under the operator RLS scope (spool migrate, rdb 0014). The running
-- image never writes 'views' (auth.IsRailOrder refuses it until row A1), so
-- the file applies before the image that does.
-- DEPLOY ORDER: wf 20 applies this before the hub that reads it rolls.
-- Live-data safety: only the CHECK is widened; no row changes. No personal
-- data, no secret.

SET LOCAL lock_timeout = '5s';

ALTER TABLE humans DROP CONSTRAINT IF EXISTS humans_rail_order_check;

ALTER TABLE humans
    ADD CONSTRAINT humans_rail_order_check
    CHECK (rail_order IS NULL
        OR (cardinality(rail_order) = 6
            AND rail_order <@ ARRAY['dm','channels','issues','topics','flow','events']::text[]
            AND rail_order @> ARRAY['dm','channels','issues','topics','flow','events']::text[])
        OR (cardinality(rail_order) = 7
            AND rail_order <@ ARRAY['dm','channels','issues','topics','flow','events','archive']::text[]
            AND rail_order @> ARRAY['dm','channels','issues','topics','flow','events','archive']::text[])
        OR (cardinality(rail_order) = 9
            AND rail_order <@ ARRAY['dm','channels','issues','topics','flow','events','archive','people','agents']::text[]
            AND rail_order @> ARRAY['dm','channels','issues','topics','flow','events','archive','people','agents']::text[])
        OR (cardinality(rail_order) = 10
            AND rail_order <@ ARRAY['dm','channels','issues','topics','flow','events','archive','people','agents','boxes']::text[]
            AND rail_order @> ARRAY['dm','channels','issues','topics','flow','events','archive','people','agents','boxes']::text[])
        OR (cardinality(rail_order) = 11
            AND rail_order <@ ARRAY['dm','channels','issues','topics','flow','events','archive','people','agents','boxes','calendar']::text[]
            AND rail_order @> ARRAY['dm','channels','issues','topics','flow','events','archive','people','agents','boxes','calendar']::text[])
        OR (cardinality(rail_order) = 12
            AND rail_order <@ ARRAY['dm','channels','issues','topics','flow','events','archive','people','agents','boxes','calendar','hours']::text[]
            AND rail_order @> ARRAY['dm','channels','issues','topics','flow','events','archive','people','agents','boxes','calendar','hours']::text[])
        OR (cardinality(rail_order) = 12
            AND rail_order <@ ARRAY['dm','channels','issues','topics','flow','events','archive','people','agents','boxes','calendar','monitoring']::text[]
            AND rail_order @> ARRAY['dm','channels','issues','topics','flow','events','archive','people','agents','boxes','calendar','monitoring']::text[])
        OR (cardinality(rail_order) = 13
            AND rail_order <@ ARRAY['dm','channels','issues','topics','flow','events','archive','people','agents','boxes','calendar','monitoring','reporting']::text[]
            AND rail_order @> ARRAY['dm','channels','issues','topics','flow','events','archive','people','agents','boxes','calendar','monitoring','reporting']::text[])
        OR (cardinality(rail_order) = 14
            AND rail_order <@ ARRAY['dm','channels','issues','topics','flow','events','archive','people','agents','boxes','calendar','monitoring','reporting','notes']::text[]
            AND rail_order @> ARRAY['dm','channels','issues','topics','flow','events','archive','people','agents','boxes','calendar','monitoring','reporting','notes']::text[])
        OR (cardinality(rail_order) = 15
            AND rail_order <@ ARRAY['dm','channels','issues','topics','flow','events','archive','people','agents','boxes','calendar','monitoring','reporting','notes','expenses']::text[]
            AND rail_order @> ARRAY['dm','channels','issues','topics','flow','events','archive','people','agents','boxes','calendar','monitoring','reporting','notes','expenses']::text[])
        OR (cardinality(rail_order) = 16
            AND rail_order <@ ARRAY['dm','channels','views','issues','topics','flow','events','archive','people','agents','boxes','calendar','monitoring','reporting','notes','expenses']::text[]
            AND rail_order @> ARRAY['dm','channels','views','issues','topics','flow','events','archive','people','agents','boxes','calendar','monitoring','reporting','notes','expenses']::text[]));
