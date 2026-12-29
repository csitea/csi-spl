# csi-spl ::: env.box.review_go (spec 206 section 2.19, SPL-9744): the paths
# whose change needs the owner's go before do_spl_review_go sends the GO
# (owner HUM-10, msg 4e58b74e). The review check holds every change when it
# cannot read this list, so an empty list, or a glob it does not take, turns
# the conf-validator red instead.
from pydantic import BaseModel, Extra, conlist, constr

# the characters spl_risk_rx takes (csi-spl-orc/src/bash/run/spl-risk-tier.func.sh)
GLOB_RX = r"^[A-Za-z0-9._/*-]+$"


class ReviewGo(BaseModel, extra=Extra.forbid):
    """The owner-go paths of the automatic GO, one glob per line."""

    fail_rounds_act: bool = False  # the count of failed reviews acts, spec 157 4.20
    owner_go_paths: conlist(constr(regex=GLOB_RX), min_items=1)
