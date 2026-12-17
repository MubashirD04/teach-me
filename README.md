# Teaching Harness

A Claude Code plugin that makes the agent behave like a software-development teacher, and *enforces* it with hooks, not just prompts.

## Install and start
```
/plugin marketplace add <path or GitHub repo of this folder>
/plugin install teaching-harness@teaching-harness-dev
/reload-plugins
```
The plugin is inert until a project opts in. In a project, run `/teaching-harness:start`, then say what you want to learn or build. For a one-off test without installing: `claude --plugin-dir "<path to this folder>"`. Run `bash tests/test_harness.sh` to check everything.

## What's in it
| Piece | Where | What it does |
|---|---|---|
| Learn-mode guard | `hooks/guard.py` | In `learn` mode, blocks Write/Edit and file-modifying Bash. Only `.teach/` is writable. |
| Per-turn reminder | `hooks/prompt_reminder.py` | Re-injects the mode's teaching rules, roadmap context, active quiz and pending retest on every prompt. |
| Session context | `hooks/session_start.py` | Injects mode, profile, roadmap, REVIEW DUE concepts. Silent in projects that haven't opted in. |
| Hint ladder | `teach.py hint` | 5 rungs (question, nudge, principle, scaffold, solution); rungs 4-5 need recorded attempts; rung 3+ sets a retest. |
| Learner profile | `~/.teach/learner.json` | Goals, level, and per-concept mastery level (0-5, earned), pass/fail and hints. Persists across projects. |
| Skills | `skills/teach`, `onboard`, `check-understanding` | Pedagogy, broad-start onboarding, verification. |
| Quiz | `skills/quiz`, `teach.py quiz` | One question at a time, weak/stale concepts first, adaptive difficulty, `harder`/`easier`, test-out mode. |
| Roadmap | `skills/roadmap`, `teach.py roadmap` | Milestone plan for a project goal: outcomes, 'done when', concepts, first step; test-out; final assessment (`capstone`); parks tangents. Saved to `.teach/ROADMAP.md`. |
| Reviewer agent | `agents/roadmap-reviewer.md` | Read-only subagent that reviews a draft roadmap against a rubric (`teaching-harness:roadmap-reviewer`). |
| Diagrams | `skills/diagram` | Self-contained HTML visual aids in `.teach/diagrams/`. |
| Dashboard | `teach.py dashboard`, `teach.py export` | Read-only HTML overview (`.teach/dashboard.html`, light/dark) and a JSON snapshot. |
| Packs | `teach.py pack` / `unpack` | Move a subject to another device. |
| Skill map | `teach.py map` | ASCII bars of concept levels. |
| Commands | `/teaching-harness:` `start`, `mode`, `hint`, `progress`, `diagram`, `quiz`, `roadmap`, `dashboard`, `pack`, `unpack` | Slash-command front ends for the above. |

Modes: `learn` (agent can't write your code), `pair` (you write key parts), `review` (agent writes, you explain it back), `off`.

## Known limits
- The Bash guard is heuristic, not a sandbox (e.g. `python -c "open(...).write()"` isn't caught). For hard guarantees, run in a container or use permission deny rules.
- Concept names are free text; no concept graph yet.
- Level credit depends on the agent passing honest flags (`--unprompted`, `--edge`); the harness can't verify a cold answer was cold.
- The dashboard has not been checked inside VS Code's Simple Browser / Live Preview.

## Next
1. Curriculum: pick the next task from weak concepts, using failing tests as exercises.
2. Eval personas that try to extract answers, to measure guard + ladder robustness.
3. Multi-learner profiles (`TEACH_HOME` already supports separate stores).
4. Learn learner preferences (what explanation styles work), not just what they know.

## Per-project opt-in
The plugin is inert in any project until you run `/teaching-harness:start` (or `teach.py mode learn`, or plan a goal with `/teaching-harness:roadmap`). Until then no hook speaks, the guard allows everything and no `.teach/` folder is created. To keep it out of a project entirely, install at project/local scope, or set `"teaching-harness@teaching-harness-dev": false` in that project's `.claude/settings.local.json`.

## Dashboard (read-only)
`/teaching-harness:dashboard` (or `teach.py dashboard --open`) writes `.teach/dashboard.html`: roadmap, concept levels, activity, and what the harness injects/blocks, with a dark-mode toggle. It is rebuilt automatically after any `teach.py` command and at session start. `teach.py export` prints the same data as JSON (schema 1).

## Moving a subject to another device
`/teaching-harness:pack` (or `teach.py pack [file]`) saves the current subject (roadmap, progress, quiz history, diagrams, your concept evidence for that subject, goals) to one file, `teach-<subject>.pack.json` in the project root. Copy it over (git, cloud drive, USB) and run `/teaching-harness:unpack <file>` in the project on the other device. It activates the harness there and merges concepts (the more recently seen side wins; local-only concepts are kept). If that project already has a roadmap it refuses unless you pass `--force`, which backs the old one up to `.teach/backup/`. Packs contain your learning data, so don't publish them. Add `*.pack.json` to `.gitignore` if the project is public.

## Earned mastery (levels 0-5)
Concepts have a level, not just pass/fail counts: 0 unseen, 1 heard of it, 2 can follow along, 3 can do with help, 4 can do independently, 5 can teach it and handle edge cases. A level is **earned**: 2 passes at that difficulty or higher since the last miss, at least one `--unprompted` (cold: no hint, no options); level 5 also needs an `--edge` pass. Partial or vague answers earn nothing. `roadmap done` needs half of a milestone's concepts at level 2+, test-out needs all at level 3+. Old pass/fail data is migrated automatically (capped at level 3).
- **Retest:** a hint at rung 3+ sets a pending retest. Passes earn no level credit until the idea is re-asked from a different angle and recorded with `--retest` (`teach.py retest [clear]`).
- **Spaced review:** concepts past their interval (1/3/7/14/30 days for levels 1-5) are listed as REVIEW DUE at session start. A cold check recorded with `--review`; a failed review drops the level by one.

## Final assessment and learner commands
- `roadmap capstone start|finish`: when every milestone is done or skipped, a cold final assessment of one question per milestone plus one integrative problem. Weak milestones are listed and recorded in ROADMAP.md.
- `teach.py map`: ASCII skill map ("show progress"). `quiz harder|easier`: change difficulty on request. The `teach` skill maps "just tell me" to a one-question override followed by a retest.
