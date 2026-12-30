# csi-spl ::: all.env.yaml, the settings shared by every env (deep-merged
# UNDER <env>.env.yaml by do_spl_merged_cnf). It holds THE domain and the hub
# env-var names; everything env-specific is in <env>.env.yaml.
from typing import Any, Dict, List, Literal, Optional
from zoneinfo import available_timezones

from pydantic import (
    BaseModel,
    Extra,
    Field,
    confloat,
    conint,
    constr,
    root_validator,
    validator,
)
from pydantic_yaml import YamlModel

from .agent_split import Box


class Cloud(BaseModel):
    """spec 076: the cloud provider the env runs on; gcp unless the cnf says otherwise."""

    provider: Literal["gcp", "none", "aws"] = "gcp"


class Dns(BaseModel):
    BASE_DOMAIN: str


class I18n(BaseModel):
    """spec 021: the WUI + hub-mail locale set and the unprefixed default."""

    default_locale: str
    locales: list

    @root_validator(skip_on_failure=True)
    def default_is_shipped(cls, values):
        if values["default_locale"] not in values["locales"]:
            raise ValueError(
                f"i18n.default_locale {values['default_locale']} is not in i18n.locales"
            )
        return values


class WorkWindow(BaseModel):
    """spec 166 rows B9 and B10 (SPL-7147): the HOLD window of one class of
    work: on days (ISO, 1 = Monday .. 7 = Sunday) from start:00 up to end:00
    in env.rhythm.timezone its queued rows stay queued and its running lanes
    are closed, then restored at end:00 (do_spl_work_windows,
    do_spl_work_window_lanes). enabled: false = never held."""

    enabled: bool = True
    start: conint(ge=0, le=23) = 8
    end: conint(ge=0, le=23) = 20
    days: List[conint(ge=1, le=7)] = [1, 2, 3, 4, 5]

    @root_validator(skip_on_failure=True)
    def start_before_end(cls, values):
        if values["start"] >= values["end"]:
            raise ValueError(
                f"work_windows start {values['start']} must be before end {values['end']}"
            )
        if not values["days"]:
            raise ValueError("work_windows days must name at least one day")
        return values


def _default_work_windows():
    return {
        "refactor": WorkWindow(),
        "perf": WorkWindow(),
        "bug": WorkWindow(enabled=False),
    }


class Rhythm(BaseModel):
    """spec 166 row B1: day and night for do_spl_rhythm_phase (night is
    night_start:00 up to night_end:00 in timezone), and the zombie sweep's
    limits (section 3.2), and the one discussion every night's reflection
    row names (row B8, SPL-9733): a full uuid, or absent (the action then
    stops with one FATAL line)."""

    timezone: str = "Europe/Berlin"
    night_start: conint(ge=0, le=23) = 20
    night_end: conint(ge=0, le=23) = 7
    zombie_idle_days: conint(ge=1) = 7
    zombie_max: conint(ge=0) = 500
    reflection_discussion: Optional[
        constr(regex=r"^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$")
    ] = None
    work_windows: Dict[constr(regex=r"^[a-z][a-z0-9_-]*$"), WorkWindow] = Field(
        default_factory=_default_work_windows
    )

    @validator("work_windows")
    def bug_is_never_held(cls, v):
        # owner HUM-10, t1 b15f4059: "the bug fixes must run constantly"
        if "bug" in v and v["bug"].enabled:
            raise ValueError(
                "work_windows.bug must not hold bug fixes (enabled: false)"
            )
        return v


class LaneEstimate(BaseModel, extra=Extra.forbid):
    """spec 199 section 2.3: what one lane uses, for a lane its box has not sampled yet."""

    cpu_cores: confloat(gt=0, allow_inf_nan=False)
    ram_mb: conint(gt=0)


class ClusterShare(BaseModel, extra=Extra.forbid):
    """spec 199 row B2 (SPL-7152): the engine settings of the workspace
    shares. The share is CPU and RAM only: an unknown key is refused, so no
    token, cost, budget or agent-share key gets in (section 2.4). Every key is
    required: all.env.yaml is the one home of the values."""

    enabled: bool
    timezone: str
    lane_estimate: LaneEstimate
    sample_max_age_s: conint(gt=0)
    waiting_max_age_s: conint(gt=0)
    min_owed_stall_tries: conint(gt=0)
    min_owed_stall_min: conint(gt=0)
    fail_open: bool

    @validator("timezone")
    def timezone_exists(cls, v):
        if v not in available_timezones():
            raise ValueError(f"timezone {v!r} is not in the tz database")
        return v


class Env(YamlModel):
    dns: Dns
    cloud: Cloud = Cloud()
    hub: Any
    auth: Any
    i18n: I18n
    mail: Any
    box: Box
    rhythm: Rhythm = Rhythm()
    cluster_share: Optional[ClusterShare] = None


class CnfModel(YamlModel):
    env: Env
