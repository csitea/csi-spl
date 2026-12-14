"""The IAM grants our terraform steps declare, read from their .tf files.

iam-analyze.py imports it; no GCP call, no terraform run. For every step with
a rendered <step>.vars.tfvars it evaluates each google_project_iam_member and
google_service_account_iam_member: project, role, member and for_each. It
knows the expressions these resources use (var, local, each.value, a service
account's email or name, a custom role's name) and nothing else: what it
cannot evaluate is returned in "unresolved" with the reason, never guessed.
"""

import json
import os
import re

KINDS = ("google_project_iam_member", "google_service_account_iam_member")
COMMENT = re.compile(r"#[^\n]*|//[^\n]*|/\*.*?\*/", re.S)
HEREDOC = re.compile(r"<<-?(\w+)\n.*?\n[ \t]*\1(?=\n|$)", re.S)
OPEN, CLOSE = "([{", ")]}"


class Unresolved(Exception):
    pass


def blank(s, fill):
    return "".join("\n" if c == "\n" else fill for c in s)


def mask(text):
    """(clean, shape), both as long as text: clean has its comments blanked,
    shape also has every string's inside as x, so a bracket found in shape is
    code. A string may hold ${...} that holds strings."""
    clean, shape, stack, i = [], [], [], 0
    while i < len(text):
        step, c = 1, text[i]
        in_str = bool(stack) and stack[-1] == '"'
        skip = None if stack else COMMENT.match(text, i)
        doc = None if stack else HEREDOC.match(text, i)
        if skip or doc:
            step = (skip or doc).end() - i
        elif in_str and c == "\\":
            step = 2
        elif in_str and text.startswith("${", i):
            stack.append("{")
            step = 2
        elif c == '"':
            stack.pop() if in_str else stack.append('"')
        elif stack and not in_str and c in "{}":
            stack.append("{") if c == "{" else stack.pop()
        part = text[i : i + step]
        clean.append(blank(part, " ") if skip else part)
        edge = not stack and not skip and not doc
        shape.append(part if edge else blank(part, " " if skip else "x"))
        i += step
    return "".join(clean), "".join(shape)


def end_of(shape, start, stop):
    """Index of the first char of `stop` outside every bracket from start."""
    depth = 0
    for i in range(start, len(shape)):
        c = shape[i]
        if depth == 0 and c in stop:
            return i
        depth += (c in OPEN) - (c in CLOSE)
    return len(shape)


def attrs(clean, shape):
    """The `name = expression` lines outside every nested block."""
    out, i = {}, 0
    line = re.compile(r"[ \t]*([A-Za-z_]\w*)[ \t]*=(?![=>])")
    while i < len(shape):
        m, end = line.match(shape, i), end_of(shape, i, "\n")
        if m:
            out[m.group(1)] = clean[m.end() : end].strip()
        i = end + 1
    return out


def load_step(tf_dir, tfvars):
    step = {"vars": {}, "locals": {}, "res": {}}
    with open(tfvars, encoding="utf-8") as fh:
        for k, v in attrs(*mask(fh.read())).items():
            try:
                step["vars"][k] = json.loads(v)
            except ValueError:
                pass  # a map or a trailing comma: unset here, so Unresolved
    head = re.compile(r'^(?:locals|resource\s+"(\w+)"\s+"([\w-]+)")\s*\{', re.M)
    for name in sorted(os.listdir(tf_dir)):
        if not name.endswith(".tf"):
            continue
        with open(os.path.join(tf_dir, name), encoding="utf-8") as fh:
            clean, shape = mask(fh.read())
        for m in head.finditer(clean):
            if shape[m.start()] != clean[m.start()] or shape[m.end() - 1] != "{":
                continue
            end = end_of(shape, m.end(), "}")
            body = attrs(clean[m.end() : end], shape[m.end() : end])
            if m.group(1):
                step["res"][(m.group(1), m.group(2))] = body
            else:
                step["locals"].update(body)
    return step


def lookup(table, key, what):
    if key not in table:
        raise Unresolved(f"{what} is not set")
    return table[key]


def ref(step, expr, each):
    """One reference, e.g. var.x or google_service_account.x.email."""
    if expr == "each.value" and each is not None:
        return each
    m = re.fullmatch(r"(var|local)\.(\w+)", expr)
    if m and m.group(1) == "var":
        return lookup(step["vars"], m.group(2), expr)
    if m:
        return value(step, lookup(step["locals"], m.group(2), expr), each)
    m = re.fullmatch(r"google_service_account\.(\w+)\.(email|name)", expr)
    if m:
        sa = lookup(step["res"], ("google_service_account", m.group(1)), expr)
        proj = value(step, sa.get("project", "var.gcp_project"), each)
        email = f"{value(step, sa['account_id'], each)}@{proj}.iam.gserviceaccount.com"
        full = f"projects/{proj}/serviceAccounts/{email}"
        return email if m.group(2) == "email" else full
    m = re.fullmatch(r"google_project_iam_custom_role\.(\w+)(\[[^\]]*\])?\.name", expr)
    if m:
        role = lookup(step["res"], ("google_project_iam_custom_role", m.group(1)), expr)
        proj = value(step, "var.gcp_project", each)
        return f"projects/{proj}/roles/{value(step, role['role_id'], each)}"
    raise Unresolved(f"cannot evaluate {expr}")


def value(step, expr, each=None):
    m = re.fullmatch(r'"((?:[^"\\$]|\$\{[^{}"]*\})*)"', expr)
    if not m:
        return ref(step, expr, each)
    return re.sub(
        r"\$\{([^{}]*)\}",
        lambda r: str(ref(step, r.group(1).strip(), each)),
        m.group(1),
    )


def instances(step, expr):
    """The each.value of every instance; [None] without a for_each."""
    if expr is None:
        return [None]
    m = re.fullmatch(r"toset\((.*)\)", expr, re.S)
    if not m:
        raise Unresolved("a for_each other than toset(...)")
    arg = m.group(1).strip()
    try:
        return json.loads(arg)
    except ValueError:
        return ref(step, arg, None)


def target(step, kind, body, each, project):
    """The dump's policy key this grant is on; None = another project."""
    if kind == "google_project_iam_member":
        on = value(step, body.get("project", "var.gcp_project"), each)
        return "project" if on == project else None
    on = value(step, body["service_account_id"], each)
    m = re.fullmatch(r"projects/([^/]+)/serviceAccounts/([^/]+)", on)
    if not m:
        raise Unresolved(f"not a service account name: {on}")
    return f"sa:{m.group(2)}" if m.group(1) == project else None


def plan_time_role(step, body):
    """The step's own custom role when its members come from a variable no
    tfvars sets (TF_VAR_<name> at plan time: a person's address is never
    committed), else None. Nothing but that resource binds such a role. A
    predefined role never qualifies: anyone may have bound that."""
    m = re.fullmatch(r"toset\(var\.(\w+)\)", body.get("for_each", ""))
    own = body["role"].startswith("google_project_iam_custom_role.")
    if not (m and own and body["member"] == "each.value"):
        return None
    if m.group(1) in step["vars"]:
        return None
    return value(step, body["role"]), m.group(1)


def add_resource(out, step, label, kind, body, project):
    late = plan_time_role(step, body)
    if late:
        if target(step, kind, body, "", project):
            out["plan_time"][("project", late[0])] = (label, late[1])
        return
    for each in instances(step, body.get("for_each")):
        res = target(step, kind, body, each, project)
        if res:
            row = (res, value(step, body["role"], each))
            out["grants"][row + (value(step, body["member"], each),)] = label


def load(tf_root, tfvars_dir, project):
    """grants: (policy, role, member) -> "<step> <resource>"; plan_time:
    (policy, role) -> (label, variable); unresolved: [(label, reason)]."""
    out = {"grants": {}, "plan_time": {}, "unresolved": []}
    suffix = ".vars.tfvars"
    steps = [f[: -len(suffix)] for f in os.listdir(tfvars_dir) if f.endswith(suffix)]
    for name in sorted(steps):
        tf_dir = os.path.join(tf_root, name)
        if not os.path.isdir(tf_dir):
            continue
        step = load_step(tf_dir, os.path.join(tfvars_dir, name + suffix))
        if step["vars"].get("gcp_project") not in (project, None):
            continue
        for (kind, res), body in sorted(step["res"].items()):
            if kind not in KINDS:
                continue
            label = f"{name} {res}"
            try:
                add_resource(out, step, label, kind, body, project)
            except Unresolved as e:
                out["unresolved"].append((label, str(e)))
    return out
