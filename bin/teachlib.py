"""Shared state helpers for the Teaching Harness.

Two stores:
  * project state   -> <project>/.teach/state.json   (mode, current task, hint level)
  * learner profile -> ~/.teach/learner.json         (goals, level, concepts; persists across projects)
"""
import json, os, time
from pathlib import Path

MODES = ("learn", "pair", "review", "off")
LADDER = {
    1: "QUESTION  - ask an open question about what they've tried / expect. No hints.",
    2: "NUDGE     - point at the relevant area or concept (file, function, error line). No code.",
    3: "PRINCIPLE - explain the underlying concept or pattern in prose, plus a tiny unrelated example.",
    4: "SCAFFOLD  - pseudocode or a skeleton with blanks for the learner to fill in.",
    5: "SOLUTION  - show the full solution, then walk through it and ask them to re-derive one part.",
}
MIN_ATTEMPTS_FOR_LEVEL = {4: 2, 5: 3}  # attempts required before escalating, unless forced


def project_dir() -> Path:
    return Path(os.environ.get("CLAUDE_PROJECT_DIR") or os.getcwd())


def teach_dir(create: bool = True) -> Path:
    """<project>/.teach. Pass create=False for reads so inactive projects are never touched."""
    d = project_dir() / ".teach"
    if create:
        d.mkdir(parents=True, exist_ok=True)
    return d


def is_active() -> bool:
    """A project has opted in to the harness once .teach/state.json exists."""
    return (project_dir() / ".teach" / "state.json").exists()


def home_dir() -> Path:
    d = Path(os.environ.get("TEACH_HOME") or Path.home() / ".teach")
    d.mkdir(parents=True, exist_ok=True)
    return d


def _load(path: Path, default):
    try:
        return json.loads(path.read_text())
    except Exception:
        return default


def _save(path: Path, data):
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(data, indent=2))
    tmp.replace(path)


def load_state():
    raw = _load(teach_dir(False) / "state.json", None)
    s = raw or {}
    s.setdefault("mode", "learn" if raw is not None else "off")   # not opted in => inert
    s.setdefault("task", None)
    s.setdefault("hint_level", 0)
    s.setdefault("attempts", 0)
    s.setdefault("solutions_shown", [])
    s.setdefault("quiz", None)
    s.setdefault("quiz_history", [])
    return s


def save_state(s):
    _save(teach_dir() / "state.json", s)


def load_learner():
    p = _load(home_dir() / "learner.json", {})
    p.setdefault("goals", [])
    p.setdefault("level", "junior")
    p.setdefault("interests", [])
    p.setdefault("concepts", {})   # name -> {pass, fail, last_seen, hints_needed}
    p.setdefault("onboarded", False)
    for c in p["concepts"].values():
        norm_concept(c)
    return p


def save_learner(p):
    _save(home_dir() / "learner.json", p)


def now():
    return time.strftime("%Y-%m-%dT%H:%M:%S")


def days_since(iso):
    """Days since an ISO timestamp; unknown counts as 30 (treated as stale)."""
    if not iso:
        return 30.0
    try:
        return (time.time() - time.mktime(time.strptime(iso, "%Y-%m-%dT%H:%M:%S"))) / 86400
    except Exception:
        return 30.0


def concept_priority(c):
    """Higher = more worth practising: weak, needed hints, low level, or stale."""
    return ((c["fail"] - c["pass"]) * 2 + c["hints_needed"] + min(days_since(c.get("last_seen")), 30) / 10
            + max(0, 3 - c.get("level", 0)) * 0.5)


# ---- mastery levels (modelled on a 0-5 scale; earned, never granted)
LEVELS = {0: "unseen", 1: "heard of it", 2: "can follow along", 3: "can do with help",
          4: "can do independently", 5: "can teach it and handle edge cases"}
REVIEW_DAYS = {1: 1, 2: 3, 3: 7, 4: 14, 5: 30}   # days before a concept is due for an unannounced re-check


def new_concept():
    return {"pass": 0, "fail": 0, "last_seen": None, "hints_needed": 0, "level": 0, "run": []}


def norm_concept(c):
    """Fill in level fields. Old pass/fail-only records become a level capped at 3 (never 'independent' unearned)."""
    for k, v in (("pass", 0), ("fail", 0), ("last_seen", None), ("hints_needed", 0)):
        c.setdefault(k, v)
    c.setdefault("run", [])
    if "level" not in c:
        seen = c["pass"] + c["fail"] + c["hints_needed"] > 0
        c["level"] = min(3, max(1, 1 + c["pass"] - c["fail"])) if seen else 0
    return c


def apply_check(c, ok, d, unprompted=False, edge=False, review=False):
    """Record one check. A level L is earned by 2 passing checks at difficulty >= L (since the last miss),
    at least one unprompted (cold recall, no hint/options); level 5 also needs an edge-case pass.
    Returns a one-line description of what changed."""
    norm_concept(c)
    c["pass" if ok else "fail"] += 1
    c["last_seen"] = now()
    old = c["level"]
    if not ok:
        c["run"] = []
        if review and old > 0:
            c["level"] = old - 1
            return f"level {old} -> {c['level']} (failed review: re-teach it, then retest from a different angle)"
        return f"level stays {old}; progress toward the next level reset"
    c["run"].append({"d": d, "unp": bool(unprompted or review), "edge": bool(edge)})
    new = old
    for L in range(5, old, -1):
        sel = [x for x in c["run"] if x["d"] >= L]
        if len(sel) >= 2 and any(x["unp"] for x in sel) and (L < 5 or any(x["edge"] for x in sel)):
            new = L; break
    if new > old:
        c["level"], c["run"] = new, []
        return f"level {old} -> {new} EARNED ({LEVELS[new]})"
    nxt = old + 1
    if nxt > 5:
        return "already level 5"
    sel = [x for x in c["run"] if x["d"] >= nxt]
    need = []
    if len(sel) < 2: need.append(f"{2 - len(sel)} more pass(es) at difficulty >= {nxt}")
    elif not any(x["unp"] for x in sel): need.append("one UNPROMPTED pass (cold: no hint, no options)")
    if nxt == 5 and not any(x["edge"] for x in sel): need.append("an edge-case pass (--edge)")
    return f"level {old} ({LEVELS[old]}); for level {nxt} still needs: " + ", ".join(need or ["nothing"])


def due_reviews(p, n=2):
    """Concepts whose spaced-review interval has elapsed (level >= 1), most overdue first."""
    due = []
    for name, c in p["concepts"].items():
        if c["level"] >= 1:
            r = days_since(c.get("last_seen")) / REVIEW_DAYS[c["level"]]
            if r >= 1: due.append((r, name))
    return [nm for _, nm in sorted(due, reverse=True)[:n]]


def log_event(kind, **data):
    """Append one line to .teach/events.jsonl (only for opted-in projects; never raises)."""
    if os.environ.get("TEACH_NO_LOG") or not is_active():
        return
    try:
        p = teach_dir() / "events.jsonl"
        with p.open("a") as f:
            f.write(json.dumps({"t": now(), "kind": kind, **data}) + "\n")
        if p.stat().st_size > 500_000:
            p.write_text("\n".join(p.read_text().splitlines()[-1000:]) + "\n")
    except Exception:
        pass
