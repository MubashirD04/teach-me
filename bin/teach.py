#!/usr/bin/env python3
"""Teaching Harness CLI. Used by slash commands, skills, and by you directly.

  teach.py status
  teach.py mode [status]|learn|pair|review|off
  teach.py task "what the learner is working on"
  teach.py attempt                 # record that the learner tried something
  teach.py hint [--force]          # escalate one rung of the ladder (gated by attempts)
  teach.py hint --reset
  teach.py concept NAME pass|fail [--unprompted] [--edge] [--review] [--retest] [--d N]
                                   # record one check. Levels 0-5 are EARNED: 2 passes at difficulty>=L, one unprompted (cold)
  teach.py map                     # ASCII skill map (the learner's 'show progress')
  teach.py retest [clear]          # show/clear the pending retest (set by hints at rung 3+)
  teach.py goal "text"             # add a learning goal
  teach.py set level|onboarded VALUE
  teach.py profile                 # print the learner profile
  teach.py quiz pick [N]           # rank concepts worth quizzing (weak / stale first)
  teach.py quiz start TOPIC [--mc|--testout] # begin a quiz (--mc = multiple choice; --testout = harder, for skipping a milestone)
  teach.py quiz answer pass|fail|partial [CONCEPT]   # record the FIRST attempt at a question
  teach.py quiz harder | easier    # learner asked for a different difficulty
  teach.py quiz status | end
  teach.py roadmap init "goal" | add ... | edit N ... | remove N | status | start N | done N | skip N --demonstrated "..." | lint | park "idea" | parked
  teach.py export                   # JSON snapshot (schema 1) of state, roadmap, concepts, events
  teach.py pack [FILE]              # save the current subject (roadmap, progress, concepts, diagrams) to one portable file
  teach.py unpack FILE [--force]    # load a pack on another device / project
  teach.py dashboard [--open]       # write .teach/dashboard.html (read-only visual overview)
  teach.py diagram "title"          # safe path for an HTML visual aid under .teach/diagrams/
"""
import sys, json
sys.path.insert(0, __import__("os").path.dirname(__file__))
from teachlib import *
from pack import cmd_pack, cmd_unpack
from export import cmd_export, cmd_dashboard
from roadmap import cmd_roadmap, load_roadmap, active_milestone, cname


def cmd_status(_):
    s, p = load_state(), load_learner()
    if not is_active():
        print("NOT ACTIVE in this project (the harness is inert here). Turn it on with `mode learn` (or /teaching-harness:start).")
    print(f"mode: {s['mode']}")
    print(f"profile file: {home_dir() / 'learner.json'}  (onboarded: {p['onboarded']})")
    print(f"task: {s['task'] or '(none)'}")
    print(f"hint level: {s['hint_level']}/5   attempts this task: {s['attempts']}")
    print(f"goals: {', '.join(p['goals']) or '(none yet)'}")
    weak = sorted(p["concepts"].items(), key=lambda kv: kv[1]["fail"] - kv[1]["pass"], reverse=True)[:5]
    if weak:
        print("shakiest concepts: " + ", ".join(f"{k} (+{v['pass']}/-{v['fail']})" for k, v in weak))


def cmd_mode(a):
    if not a or a[0] == "status":
        return cmd_status(a)
    if a[0] not in MODES:
        print(f"usage: mode {'|'.join(MODES)}"); return 1
    s = load_state(); s["mode"] = a[0]; save_state(s)
    print(f"mode set to {a[0]}")


def cmd_task(a):
    s = load_state()
    s.update(task=" ".join(a) or None, hint_level=0, attempts=0); save_state(s)
    print(f"task: {s['task']} (hint ladder reset)")


def cmd_attempt(_):
    s = load_state(); s["attempts"] += 1; save_state(s)
    print(f"attempts: {s['attempts']}")


def cmd_hint(a):
    s = load_state()
    if "--reset" in a:
        s["hint_level"] = 0; s["attempts"] = 0; save_state(s); print("hint ladder reset"); return
    nxt = min(s["hint_level"] + 1, 5)
    need = MIN_ATTEMPTS_FOR_LEVEL.get(nxt, 0)
    if s["attempts"] < need and "--force" not in a:
        print(f"HOLD at level {s['hint_level'] or 1}: level {nxt} needs {need} recorded attempts "
              f"(have {s['attempts']}). Ask the learner to try again, then run `attempt`. "
              f"Use --force only if the learner explicitly demands it.")
        return
    s["hint_level"] = nxt
    if nxt == 5:
        s["solutions_shown"].append({"task": s["task"], "at": now()})
    save_state(s)
    print(f"LEVEL {nxt}: {LADDER[nxt]}")
    # hints are evidence about the learner
    if s["task"]:
        p = load_learner()
        c = p["concepts"].setdefault(s["task"], new_concept())
        c["hints_needed"] = max(c["hints_needed"], nxt); c["last_seen"] = now(); save_learner(p)
    if nxt >= 3:
        s["retest"] = {"task": s["task"] or "current task", "level": nxt, "at": now()}; save_state(s)
        print("RETEST REQUIRED: this hint explained the idea. Once they have used it, ask about the same idea from a DIFFERENT angle "
              "and record it with `concept NAME pass|fail --retest`. Until then new passes earn no level credit.")


def _flags(a):
    """Split CLI words into (plain words, flags set, difficulty or None)."""
    words, fl, d, i = [], set(), None, 0
    while i < len(a):
        x = a[i]
        if x == "--d" and i + 1 < len(a) and a[i + 1].isdigit():
            d = max(1, min(5, int(a[i + 1]))); i += 2; continue
        if x in ("--unprompted", "--edge", "--review", "--retest"):
            fl.add(x[2:])
        else:
            words.append(x)
        i += 1
    return words, fl, d


def record_check(p, s, name, ok, fl, d=None):
    """Apply one check to concept `name`; honours the retest-pending rule. Caller saves p and s."""
    c = norm_concept(p["concepts"].setdefault(name, new_concept()))
    d = d or min(5, c["level"] + 1)
    if s.get("retest") and "retest" not in fl:
        c["pass" if ok else "fail"] += 1; c["last_seen"] = now()
        return (f"{'pass' if ok else 'fail'} recorded but NO LEVEL CREDIT: a retest is pending ({s['retest']['task']}). "
                "Ask the same idea from a different angle, then record it with --retest.")
    if "retest" in fl and s.get("retest"):
        if ok: s["retest"] = None
        else: return "retest failed: the explanation has not landed yet. Re-teach differently, retest again."
    return apply_check(c, ok, d, unprompted="unprompted" in fl, edge="edge" in fl, review="review" in fl)


def cmd_concept(a):
    words, fl, d = _flags(a)
    if len(words) < 2 or words[-1] not in ("pass", "fail"):
        print("usage: concept NAME pass|fail [--unprompted] [--edge] [--review] [--retest] [--d N]"); return 1
    name, res = " ".join(words[:-1]), words[-1]
    p, s = load_learner(), load_state()
    msg = record_check(p, s, name, res == "pass", fl, d)
    save_learner(p); save_state(s)
    print(f"{name}: +{p['concepts'][name]['pass']}/-{p['concepts'][name]['fail']} | {msg}")


def cmd_retest(a):
    s = load_state()
    if a and a[0] == "clear":
        s["retest"] = None; save_state(s); print("retest cleared"); return
    r = s.get("retest")
    print(f"RETEST PENDING after a level-{r['level']} hint on '{r['task']}': ask the same idea from a different angle, "
          "then `concept NAME pass|fail --retest`." if r else "no retest pending")


def cmd_goal(a):
    p = load_learner(); p["goals"].append(" ".join(a)); save_learner(p); print("goal added")


def cmd_set(a):
    if len(a) < 2 or a[0] not in ("level", "onboarded"):
        print("usage: set level|onboarded VALUE"); return 1
    p = load_learner(); p[a[0]] = (a[1] == "true") if a[0] == "onboarded" else " ".join(a[1:]); save_learner(p)
    print(f"{a[0]} = {p[a[0]]}")


def cmd_diagram(a):
    import re
    title = " ".join(a).strip()
    if not title:
        print("usage: diagram \"title\""); return 1
    slug = re.sub(r"[^a-z0-9]+", "-", title.lower()).strip("-")[:60] or "diagram"
    d = teach_dir() / "diagrams"; d.mkdir(parents=True, exist_ok=True)
    path, n = d / f"{slug}.html", 2
    while path.exists():
        path = d / f"{slug}-{n}.html"; n += 1
    rel = path.relative_to(project_dir())
    s = load_state(); s.setdefault("diagrams", []).append({"title": title, "path": str(rel), "at": now()}); save_state(s)
    print(rel)


DIFFICULTY = {
    1: "RECALL - name the term / say what X does",
    2: "READ & PREDICT - trace a small snippet (<=12 lines) and say what it prints/returns",
    3: "SPOT THE BUG / FILL THE BLANK - one realistic mistake or missing piece",
    4: "MODIFY or COMPARE - change code for a new requirement, or weigh two approaches",
    5: "UNFAMILIAR TERRITORY - debug or design something new, reasoning aloud",
}
START_LEVEL = {"beginner": 1, "junior": 2, "junior+": 3, "intermediate": 3, "senior": 4}


def _concept(p, name):
    return norm_concept(p["concepts"].setdefault(name, new_concept()))


def _priority(c):
    return concept_priority(c)


def cmd_quiz(a):
    sub, rest = (a[0], a[1:]) if a else ("status", [])
    s, p = load_state(), load_learner()
    q = s.get("quiz")
    if sub == "pick":
        n = int(rest[0]) if rest and rest[0].isdigit() else 5
        ranked = sorted(p["concepts"].items(), key=lambda kv: _priority(kv[1]), reverse=True)[:n]
        rm = load_roadmap(); am = active_milestone(rm) if rm else None
        if am:
            print(f"CURRENT MILESTONE {am['id']} ({am['title']}) - quiz these first:")
            for c in am["concepts"]:
                k = norm_concept(p["concepts"].get(cname(c)) or new_concept())
                print(f"  {cname(c)}  (level {k['level']}, +{k['pass']}/-{k['fail']})")
            if ranked: print("other weak/stale concepts:")
        if not ranked and not am:
            print("NO HISTORY: ask the learner what they want to be quizzed on. "
                  f"Goals: {', '.join(p['goals']) or '(none)'}. Current task: {s['task'] or '(none)'}.")
            return
        dr = due_reviews(p)
        if dr: print("REVIEW DUE (ask cold, unannounced, then record with --review): " + ", ".join(dr))
        for name, c in ranked:
            print(f"{'  ' if am else ''}{name}  (level {c['level']}, +{c['pass']}/-{c['fail']}, hints {c['hints_needed']}, last seen {days_since(c['last_seen']):.0f}d ago)")
    elif sub == "start":
        mc, testout = "--mc" in rest, "--testout" in rest
        topic = " ".join(x for x in rest if x not in ("--mc", "--testout")).strip()
        if not topic:
            print("usage: quiz start TOPIC [--mc]"); return 1
        lvl = START_LEVEL.get(p["level"], 2)
        c = p["concepts"].get(topic)
        if c and c["fail"] > c["pass"]:
            lvl = max(1, lvl - 1)
        if testout:
            lvl = max(3, lvl)
        s["quiz"] = {"topic": topic, "format": "multiple-choice" if mc else "open-ended", "difficulty": lvl,
                     "floor": 3 if testout else 1, "testout": testout,
                     "asked": 0, "streak": 0, "results": [], "started": now()}
        save_state(s)
        print(f"quiz started: {topic} [{s['quiz']['format']}] difficulty {lvl}: {DIFFICULTY[lvl]}"
              + (" | TEST-OUT: difficulty never drops below 3, one question per milestone concept, no hints, no recall questions" if testout else ""))
    elif sub == "answer":
        if not q:
            print("no active quiz; run `quiz start TOPIC` first"); return 1
        words, fl, _d = _flags(rest)
        if not words or words[0] not in ("pass", "fail", "partial"):
            print("usage: quiz answer pass|fail|partial [CONCEPT] [--unprompted] [--edge] [--review] [--retest]"); return 1
        res, concept = words[0], (" ".join(words[1:]) or q["topic"])
        q["asked"] += 1
        note = ""
        if res in ("pass", "fail"):
            note = record_check(p, s, concept, res == "pass", fl, q["difficulty"])
            save_learner(p)
        else:
            note = "partial: no level credit"
        q["results"].append({"concept": concept, "result": res, "difficulty": q["difficulty"]})
        if res == "pass":
            q["streak"] += 1
            if q["streak"] >= 2 and q["difficulty"] < 5:
                q["difficulty"] += 1; q["streak"] = 0
        else:
            q["streak"] = 0
            if res == "fail" and q["difficulty"] > q.get("floor", 1):
                q["difficulty"] -= 1
        save_state(s)
        d = q["difficulty"]
        print(f"recorded {res} for '{concept}' (question {q['asked']}): {note}. Next question difficulty {d}: {DIFFICULTY[d]}")
    elif sub in ("harder", "easier"):
        if not q:
            print("no active quiz; the learner's request applies to the next quiz: start it one step " + sub); return
        q["difficulty"] = max(q.get("floor", 1), min(5, q["difficulty"] + (1 if sub == "harder" else -1))); q["streak"] = 0
        save_state(s); print(f"difficulty now {q['difficulty']}: {DIFFICULTY[q['difficulty']]}")
    elif sub == "status":
        if not q:
            print("no active quiz"); return
        print(f"quiz: {q['topic']} [{q['format']}] asked {q['asked']}, difficulty {q['difficulty']}: {DIFFICULTY[q['difficulty']]}")
    elif sub == "end":
        if not q:
            print("no active quiz"); return
        r = q["results"]
        n = lambda k: sum(1 for x in r if x["result"] == k)
        print(f"quiz on '{q['topic']}': {len(r)} asked - {n('pass')} pass, {n('partial')} partial, {n('fail')} fail")
        weak = sorted({x["concept"] for x in r if x["result"] != "pass"})
        solid = sorted({x["concept"] for x in r if x["result"] == "pass"} - set(weak))
        if solid: print("solid: " + ", ".join(solid))
        if weak: print("revisit: " + ", ".join(weak))
        s["quiz_history"].append({"topic": q["topic"], "at": now(), "results": r}); s["quiz"] = None; save_state(s)
    else:
        print("usage: quiz pick|start|answer|harder|easier|status|end"); return 1


def cmd_map(a):
    """ASCII skill map: current milestone concepts, else every recorded concept."""
    p = load_learner(); rm = load_roadmap(); am = active_milestone(rm) if rm else None
    if am:
        names, title = [cname(c) for c in am["concepts"]], f"Milestone {am['id']}: {am['title']}"
    else:
        names, title = [k for k, v in p["concepts"].items() if v["level"] > 0 or v["pass"] + v["fail"] > 0], "Your concepts"
    names = [n for n in names if len(n) < 60]
    if not names:
        print("No concepts recorded yet."); return
    lv = {n: (p["concepts"].get(n) or {}).get("level", 0) for n in names}
    pct = round(sum(lv.values()) / (5 * len(names)) * 100)
    w = min(28, max(len(n) for n in names))
    print(f"{title}   overall {pct}%")
    for n in names:
        print(f"  {n[:w]:<{w}}  {'█' * lv[n]}{'░' * (5 - lv[n])}  {lv[n]}/5  {LEVELS[lv[n]]}")
    print("Levels are earned: 2 passes at that difficulty, one of them cold.")


def cmd_profile(_):
    print(json.dumps(load_learner(), indent=2))


CMDS = {"status": cmd_status, "mode": cmd_mode, "task": cmd_task, "attempt": cmd_attempt,
        "hint": cmd_hint, "concept": cmd_concept, "retest": cmd_retest, "map": cmd_map, "goal": cmd_goal, "set": cmd_set, "profile": cmd_profile, "diagram": cmd_diagram, "quiz": cmd_quiz, "roadmap": cmd_roadmap, "export": cmd_export, "pack": cmd_pack, "unpack": cmd_unpack, "dashboard": cmd_dashboard}

if __name__ == "__main__":
    if len(sys.argv) < 2 or sys.argv[1] not in CMDS:
        print(__doc__); sys.exit(1)
    if sys.argv[1] not in ("export", "dashboard", "status", "profile"):
        log_event("cli", cmd=" ".join(sys.argv[1:])[:200])
    sys.exit(CMDS[sys.argv[1]](sys.argv[2:]) or 0)
