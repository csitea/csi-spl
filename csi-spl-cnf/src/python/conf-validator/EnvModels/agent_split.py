# csi-spl ::: env.box.agent_split_by_kind (spec 115 CNF-1), shared by the
# all.env.yaml model and the cloud env model. The table rules of spec 115
# section 2 are enforced here, so a bad row turns the conf-validator red
# before tpl-gen renders anything.
from typing import Dict, Literal, Optional
from pydantic import BaseModel, Extra, conint, root_validator, validator

from .agent_model import AgentModel
from .agy_fallback import AgyFallback
from .review_go import ReviewGo

# codex: spec 161, SPL-5454 (never secret-class: SECRET_VENDORS below)
VENDORS = ("agy", "mistral", "claude", "grok", "qwen", "codex")
KINDS = (
    "specs_and_docs",
    "tests",
    "simple_coding",
    "complex_coding",
    "i18n",
    "secret",
    "orchestration",
    # spec 177 5.3: the Reporter's round, no code, not secret-class
    "reporting",
)
# agy may write code in these (owner HUM-10, t1 71b557a8, msg dc673043,
# 2026-11-04: lift "agy writes no code"); the data rule below still holds
CODING_KINDS = ("tests", "simple_coding", "complex_coding")
# the data rule, owner msgs 803c3b38, 26117740, 474f32a0: the secret-class
# kinds (orchestration: owner msgs a1e5c678, ff1baf01) take only these;
# agy since owner HUM-10, t1 bc110159, msgs 6bc5e849, b846aec4 (SPL-7604)
SECRET_KINDS = ("secret", "orchestration")
SECRET_VENDORS = ("claude", "grok", "mistral", "agy")
# owner HUM-10, t1 b61851fb, msg 91bf8278 (2026-10-17): "Docs and reviews
# only, no coding": mistral is 0 and never the backup in these kinds while
# env.box.agent_split.mistral_coding_allowed is not true
MISTRAL_NO_CODE_KINDS = CODING_KINDS + SECRET_KINDS

Weight = conint(ge=0, le=100)


class KindRow(BaseModel, extra=Extra.forbid):
    """One kind's weights out of 100 (a vendor left out is 0) and its backup."""

    agy: Weight = 0
    mistral: Weight = 0
    claude: Weight = 0
    grok: Weight = 0
    qwen: Weight = 0
    codex: Weight = 0
    backup: Literal["agy", "mistral", "claude", "grok", "qwen", "codex"]

    @root_validator(skip_on_failure=True)
    def sums_to_100_with_one_main(cls, values):
        weights = {v: values[v] for v in VENDORS}
        total = sum(weights.values())
        if total != 100:
            raise ValueError(f"weights sum to {total}, not 100")
        top = max(weights.values())
        mains = [v for v, w in weights.items() if w == top]
        if len(mains) != 1:
            raise ValueError(f"main is a tie between {', '.join(mains)} at {top}")
        if values["backup"] == mains[0]:
            raise ValueError(f"backup {values['backup']} is the main")
        return values

    def main(self) -> str:
        return max(VENDORS, key=lambda v: getattr(self, v))


class ReviewSplit(BaseModel, extra=Extra.forbid):
    """env.box.agent_split_review (spec 115 section 13, SPL-7253): the code
    reviews row and its policy. Mistral sits on no review (owner HUM-10, t1
    91992830, msgs 65a45673 and 591ca574): 0, never the backup."""

    code_review: KindRow
    same_vendor_fallback: bool = False
    exception_hours: conint(ge=1, le=168) = 24

    @validator("code_review")
    def mistral_reviews_nothing(cls, row):
        if row.mistral != 0 or row.backup == "mistral":
            raise ValueError(
                "code_review: mistral sits on no review (weight 0, never the backup;"
                " owner msgs 65a45673, 591ca574)"
            )
        return row


class Box(BaseModel, extra=Extra.allow):
    """env.box: agent_split_by_kind, agent_split_review, agent_model (spec 184) and review_go (spec 206) are modelled; the other keys pass through."""

    agent_split_by_kind: Optional[Dict[str, KindRow]]
    agent_split_review: Optional[ReviewSplit]
    agent_model: Optional[AgentModel]
    review_go: Optional[ReviewGo]

    @root_validator(skip_on_failure=True)
    def mistral_writes_no_code(cls, values):
        rows = values.get("agent_split_by_kind")
        split = values.get("agent_split") or {}
        if rows is None or (
            isinstance(split, dict) and split.get("mistral_coding_allowed") is True
        ):
            return values
        for kind in MISTRAL_NO_CODE_KINDS:
            row = rows[kind]
            if row.mistral != 0 or row.backup == "mistral":
                raise ValueError(
                    f"{kind}: mistral writes no code, docs and reviews only"
                    " (weight 0, never the backup; owner msg 91bf8278)"
                )
        return values

    @root_validator(skip_on_failure=True)
    def agy_fallback_rules(cls, values):
        # spec 184 section 10 (SPL-6661): env.box.agent_split.agy_fallback
        split = values.get("agent_split")
        if isinstance(split, dict) and split.get("agy_fallback") is not None:
            AgyFallback.parse_obj(split["agy_fallback"])
        return values

    @validator("agent_split_by_kind")
    def kind_rules(cls, rows):
        if rows is None:
            return rows
        unknown = sorted(set(rows) - set(KINDS))
        missing = [k for k in KINDS if k not in rows]
        if unknown or missing:
            raise ValueError(f"kinds unknown: {unknown}, missing: {missing}")
        for kind in SECRET_KINDS:
            row = rows[kind]
            others = [
                v for v in VENDORS if v not in SECRET_VENDORS and getattr(row, v) != 0
            ]
            if others or row.backup not in SECRET_VENDORS:
                raise ValueError(
                    f"{kind}: only claude, grok, mistral and agy may be non-zero or the backup"
                )
        return rows
