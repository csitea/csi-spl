# spec 115 section 13 (SPL-7253): env.box.agent_split_review, the Code
# reviews row of Workspace settings -> Vendor split and its policy. The real
# all.env.yaml holds today's rule (owner HUM-10 msg 10ce89de, poll 0ad69890
# answer T): agy 100, backup claude, no same-vendor fallback, 24 h. Each rule
# has a control that turns the validator red.
#   cd csi-spl-cnf/src/python/conf-validator && python3 -m unittest discover
import copy
import unittest
from pathlib import Path

from pydantic import ValidationError

from EnvModels import AllEnv

ALL_ENV = Path(__file__).resolve().parents[4] / "csi-spl" / "all.env.yaml"

TODAY = {
    "code_review": {"agy": 100, "backup": "claude"},
    "same_vendor_fallback": False,
    "exception_hours": 24,
}


def _all_env(review):
    return {
        "env": {
            "dns": {"BASE_DOMAIN": "example.com"},
            "hub": {},
            "auth": {},
            "mail": {},
            "box": {"agent_split": {"claude": 60}, "agent_split_review": review},
            "i18n": {"default_locale": "en", "locales": ["en"]},
        }
    }


class AgentSplitReviewTest(unittest.TestCase):
    def assertRed(self, review, needle):
        with self.assertRaises(ValidationError) as cm:
            AllEnv.parse_obj(_all_env(review))
        self.assertIn(needle, str(cm.exception))

    def test_all_env_yaml_holds_todays_rule(self):
        r = AllEnv.parse_raw(ALL_ENV.read_text()).env.box.agent_split_review
        self.assertEqual(
            (r.code_review.main(), r.code_review.backup), ("agy", "claude")
        )
        self.assertEqual(r.code_review.agy, 100)
        self.assertFalse(r.same_vendor_fallback)
        self.assertEqual(r.exception_hours, 24)

    def test_the_owners_numbers_are_green(self):
        # owner msg 01c4012c: agy 70, grok 30, backup claude, fallback on
        AllEnv.parse_obj(
            _all_env(
                {
                    "code_review": {"agy": 70, "grok": 30, "backup": "claude"},
                    "same_vendor_fallback": True,
                    "exception_hours": 24,
                }
            )
        )

    def test_mistral_as_a_share_is_red(self):
        r = copy.deepcopy(TODAY)
        r["code_review"] = {"agy": 90, "mistral": 10, "backup": "claude"}
        self.assertRed(r, "mistral sits on no review")

    def test_mistral_as_the_backup_is_red(self):
        r = copy.deepcopy(TODAY)
        r["code_review"]["backup"] = "mistral"
        self.assertRed(r, "mistral sits on no review")

    def test_the_split_rules_hold(self):
        r = copy.deepcopy(TODAY)
        r["code_review"] = {"agy": 50, "claude": 50, "backup": "grok"}
        self.assertRed(r, "tie")

    def test_hours_out_of_range_are_red(self):
        for h in (0, 169):
            r = copy.deepcopy(TODAY)
            r["exception_hours"] = h
            self.assertRed(r, "exception_hours")

    def test_an_unknown_key_is_red(self):
        r = copy.deepcopy(TODAY)
        r["barred"] = ["mistral"]
        self.assertRed(r, "barred")


if __name__ == "__main__":
    unittest.main()
