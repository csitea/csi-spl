# spec 206 section 2.19 (SPL-9744): env.box.review_go.owner_go_paths, the
# conf-validator model EnvModels/review_go.py.
#   cd csi-spl-cnf/src/python/conf-validator && python3 -m unittest tests.test_review_go
import unittest
from pathlib import Path

import yaml
from pydantic import ValidationError

from EnvModels.agent_split import Box

ALL_ENV = Path(__file__).resolve().parents[4] / "csi-spl" / "all.env.yaml"


class ReviewGoTest(unittest.TestCase):
    def assertRed(self, block, needle):
        with self.assertRaises(ValidationError) as cm:
            Box.parse_obj({"review_go": block})
        self.assertIn(needle, str(cm.exception))

    def test_1_shipped_list_names_terraform(self):
        block = yaml.safe_load(ALL_ENV.read_text())["env"]["box"]["review_go"]
        paths = Box.parse_obj({"review_go": block}).review_go.owner_go_paths
        for glob in ("csi-spl-iac/src/terraform/**", "**/*.tf", "**/*.tfvars"):
            self.assertIn(glob, paths)

    def test_2_an_empty_list_is_red(self):
        self.assertRed({"owner_go_paths": []}, "at least 1 item")

    def test_3_a_glob_the_check_cannot_read_is_red(self):
        for glob in ("csi-spl-iac/src/tpl/%org%/**", "a b", "x[0-9].tf", ""):
            self.assertRed({"owner_go_paths": [glob]}, "string does not match regex")

    def test_4_an_unknown_key_is_red(self):
        self.assertRed({"owner_go_paths": ["**/*.tf"], "paths": []}, "extra fields")


if __name__ == "__main__":
    unittest.main()
