# spec 199 row B2 (SPL-7152): env.cluster_share, the engine settings of the
# workspace shares, model EnvModels/all.py ClusterShare.
#   cd csi-spl-cnf/src/python/conf-validator && python3 -m unittest tests.test_cluster_share
import copy
import unittest
from pathlib import Path

import yaml
from pydantic import ValidationError

from EnvModels import AllEnv

ALL_ENV = Path(__file__).resolve().parents[4] / "csi-spl" / "all.env.yaml"
SHIPPED = yaml.safe_load(ALL_ENV.read_text())


def parse(change):
    """The model of the real all.env.yaml after change(block)."""
    doc = copy.deepcopy(SHIPPED)
    change(doc["env"]["cluster_share"])
    return AllEnv.parse_obj(doc).env.cluster_share


class ClusterShareTest(unittest.TestCase):
    def assertRed(self, change, key, needle):
        with self.assertRaises(ValidationError) as cm:
            parse(change)
        errors = [e for e in cm.exception.errors() if key in e["loc"]]
        self.assertTrue(errors, str(cm.exception))
        self.assertIn(needle, errors[0]["msg"])

    def test_1_the_shipped_block_is_valid_and_off(self):
        share = parse(lambda b: None)
        self.assertIs(share.enabled, False)
        self.assertEqual(share.timezone, "Europe/Berlin")
        self.assertGreater(share.lane_estimate.cpu_cores, 0)
        self.assertGreater(share.lane_estimate.ram_mb, 0)

    def test_2_a_timezone_not_in_the_tz_database_is_red(self):
        for bad in ("Europe/Atlantis", "europe/berlin", "CEST", "", "../etc", " UTC"):
            with self.subTest(bad):
                self.assertRed(
                    lambda b: b.update(timezone=bad), "timezone", "tz database"
                )

    def test_3_a_lane_estimate_not_above_zero_is_red(self):
        for key in ("cpu_cores", "ram_mb"):
            for bad in (-1, 0):
                with self.subTest(key=key, bad=bad):
                    self.assertRed(
                        lambda b: b["lane_estimate"].update({key: bad}),
                        key,
                        "greater than 0",
                    )

    def test_4_a_cost_token_or_agent_key_is_red(self):
        # the owner's rule: tokens and cost are shown, never enforced (spec 2.4)
        for key in ("daily_cost_budget_usd", "max_tokens", "agent_share_pct"):
            with self.subTest(key):
                self.assertRed(lambda b: b.update({key: 5}), key, "extra fields")
                self.assertRed(
                    lambda b: b["lane_estimate"].update({key: 5}), key, "extra fields"
                )

    def test_5_a_missing_key_is_red(self):
        for key in SHIPPED["env"]["cluster_share"]:
            with self.subTest(key):
                self.assertRed(lambda b: b.pop(key), key, "field required")

    def test_6_an_age_or_a_stall_bound_below_1_is_red(self):
        for key in (
            "sample_max_age_s",
            "waiting_max_age_s",
            "min_owed_stall_tries",
            "min_owed_stall_min",
        ):
            with self.subTest(key):
                self.assertRed(lambda b: b.update({key: 0}), key, "greater than")


if __name__ == "__main__":
    unittest.main()
