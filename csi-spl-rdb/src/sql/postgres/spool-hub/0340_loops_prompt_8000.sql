-- 0340_loops_prompt_8000.sql - a loop's prompt may hold up to 8000
-- characters, not 4000 (spec 182 v0.16, SPL-7003; owner HUM-10, csitea
-- topic e33eba0a, msg 9fda812a: "add twice of the amount of the loop text
-- area , becuase the text does not fit", verbatim; form dd61be71, answer msg
-- ea3013b3: "A - Cap 8000 characters"). Forward-only, idempotent.
--
-- The prompt CHECK of topic_loops (rdb 0301) and of channel_loops (rdb
-- 0338) is dropped and added again at 8000. One Go constant (store
-- TopicLoopPromptMax) validates both tables, so both move together. Every
-- other CHECK is unchanged.
--
-- Live-data safety: the new CHECK is wider than the old one, so every
-- stored row passes it; it is added NOT VALID, so neither table is scanned
-- under the ACCESS EXCLUSIVE lock, and every new or changed row is
-- checked. lock_timeout bounds the wait for that lock. No personal data,
-- no secret.
SET LOCAL lock_timeout = '5s';

ALTER TABLE topic_loops DROP CONSTRAINT IF EXISTS topic_loops_prompt_check;
ALTER TABLE topic_loops ADD CONSTRAINT topic_loops_prompt_check
    CHECK (prompt <> '' AND length(prompt) <= 8000) NOT VALID;

ALTER TABLE channel_loops DROP CONSTRAINT IF EXISTS channel_loops_prompt_check;
ALTER TABLE channel_loops ADD CONSTRAINT channel_loops_prompt_check
    CHECK (prompt <> '' AND length(prompt) <= 8000) NOT VALID;
