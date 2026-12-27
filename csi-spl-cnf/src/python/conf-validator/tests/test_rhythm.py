# spec 166 row B1: env.rhythm, the day and night of do_spl_rhythm_phase.
# night_start and night_end are hours 0..23; the real all.env.yaml carries
# the spec's window (20 to 7, Europe/Berlin).
#   cd csi-spl-cnf/src/python/conf-validator && python3 -m unittest discover
import unittest
from pathlib import Path

from pydantic import ValidationError

from EnvModels import AllEnv
from EnvModels.all import Rhythm

ALL_ENV = Path(__file__).resolve().parents[4] / "csi-spl" / "all.env.yaml"


def _all_env(**rhythm):
    return {
        "env": {
            "dns": {"BASE_DOMAIN": "example.com"},
            "rhythm": rhythm,
            "hub": {},
            "auth": {},
            "mail": {},
            "box": {},
            "i18n": {"default_locale": "en", "locales": ["en"]},
        }
    }


class RhythmTest(unittest.TestCase):
    def test_all_env_yaml_carries_the_spec_window(self):
        r = AllEnv.parse_raw(ALL_ENV.read_text()).env.rhythm
        self.assertEqual(
            (r.timezone, r.night_start, r.night_end, r.zombie_idle_days, r.zombie_max),
            ("Europe/Berlin", 20, 7, 7, 500),
        )

    def test_hours_0_and_23_are_accepted(self):
        r = AllEnv.parse_obj(_all_env(night_start=0, night_end=23)).env.rhythm
        self.assertEqual((r.night_start, r.night_end), (0, 23))

    def test_night_start_outside_0_23_is_refused(self):
        for bad in (24, -1, 99):
            with self.assertRaises(ValidationError) as cm:
                AllEnv.parse_obj(_all_env(night_start=bad))
            self.assertIn("night_start", str(cm.exception))
        with self.assertRaises(ValidationError):
            Rhythm(night_end=24)

    def test_all_env_yaml_names_the_reports_discussion(self):
        # SPL-9733: every night's reflection goes into one discussion of
        # #reports (owner HUM-10, t1 1b31d6b1 msg e80d9623)
        r = AllEnv.parse_raw(ALL_ENV.read_text()).env.rhythm
        self.assertEqual(
            r.reflection_discussion, "1b31d6b1-4303-4834-a417-9e3eb43c60ef"
        )

    def test_reflection_discussion_not_a_full_uuid_is_refused(self):
        for bad in ("1b31d6b1", "1B31D6B1-4303-4834-a417-9e3eb43c60ef", "t1"):
            with self.assertRaises(ValidationError) as cm:
                AllEnv.parse_obj(_all_env(reflection_discussion=bad))
            self.assertIn("reflection_discussion", str(cm.exception))

    def test_all_env_yaml_carries_the_work_windows(self):
        # spec 166 rows B9 and B10: refactor and perf held Mon-Fri 08 to 20,
        # bug never held
        w = AllEnv.parse_raw(ALL_ENV.read_text()).env.rhythm.work_windows
        for c in ("refactor", "perf"):
            h = w[c]
            self.assertEqual(
                (h.enabled, h.start, h.end, h.days), (True, 8, 20, [1, 2, 3, 4, 5]), c
            )
        self.assertFalse(w["bug"].enabled)

    def test_absent_work_windows_are_the_default_table(self):
        w = AllEnv.parse_obj(_all_env()).env.rhythm.work_windows
        self.assertEqual(sorted(w), ["bug", "perf", "refactor"])
        self.assertEqual(
            (w["perf"].enabled, w["perf"].start, w["perf"].end), (True, 8, 20)
        )
        self.assertFalse(w["bug"].enabled)

    def test_a_class_window_of_its_own(self):
        w = AllEnv.parse_obj(
            _all_env(work_windows={"docs": {"start": 9, "end": 17, "days": [6, 7]}})
        ).env.rhythm.work_windows
        self.assertEqual(
            (w["docs"].start, w["docs"].end, w["docs"].days), (9, 17, [6, 7])
        )

    def test_bug_fixes_are_never_held(self):
        # owner HUM-10, t1 b15f4059: "the bug fixes must run constantly"
        for bad in ({"bug": {}}, {"bug": {"enabled": True}}):
            with self.assertRaises(ValidationError, msg=str(bad)) as cm:
                AllEnv.parse_obj(_all_env(work_windows=bad))
            self.assertIn("work_windows", str(cm.exception))
        AllEnv.parse_obj(_all_env(work_windows={"bug": {"enabled": False}}))

    def test_work_windows_bad_values_are_refused(self):
        for bad in (
            {"start": 20, "end": 8},
            {"start": 8, "end": 8},
            {"end": 24},
            {"days": [0]},
            {"days": [8]},
            {"days": []},
        ):
            with self.assertRaises(ValidationError, msg=str(bad)) as cm:
                AllEnv.parse_obj(_all_env(work_windows={"refactor": bad}))
            self.assertIn("work_windows", str(cm.exception))
        with self.assertRaises(ValidationError):
            AllEnv.parse_obj(_all_env(work_windows={"Perf Round": {}}))

    def test_absent_rhythm_is_the_spec_window(self):
        doc = _all_env()
        del doc["env"]["rhythm"]
        r = AllEnv.parse_obj(doc).env.rhythm
        self.assertEqual(
            (r.night_start, r.night_end, r.timezone), (20, 7, "Europe/Berlin")
        )


if __name__ == "__main__":
    unittest.main()
