#!/usr/bin/env bash
# Smoke tests for the guard hook and CLI. Run: bash tests/test_harness.sh
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export CLAUDE_PROJECT_DIR="$(mktemp -d)" TEACH_HOME="$(mktemp -d)"
T() { python3 "$ROOT/bin/teach.py" "$@"; }; G() { python3 "$ROOT/hooks/guard.py"; }
pass=0; fail=0
ok()  { pass=$((pass+1)); echo "ok   - $1"; }
bad() { fail=$((fail+1)); echo "FAIL - $1"; }
denied() { echo "$1" | G | grep -q '"deny"'; }

T mode learn >/dev/null
denied '{"tool_name":"Write","tool_input":{"file_path":"'$CLAUDE_PROJECT_DIR'/app.py"}}' && ok "learn blocks Write" || bad "learn blocks Write"
denied '{"tool_name":"Edit","tool_input":{"file_path":"app.py"}}' && ok "learn blocks relative Edit" || bad "learn blocks relative Edit"
denied '{"tool_name":"Write","tool_input":{"file_path":"'$CLAUDE_PROJECT_DIR'/.teach/scratch/demo.py"}}' && bad "scratch writable" || ok "scratch writable"
denied '{"tool_name":"Write","tool_input":{"file_path":"'$CLAUDE_PROJECT_DIR'/.teach/../app.py"}}' && ok "path traversal blocked" || bad "path traversal blocked"
denied '{"tool_name":"Bash","tool_input":{"command":"echo hi > app.py"}}' && ok "bash redirect blocked" || bad "bash redirect blocked"
denied '{"tool_name":"Bash","tool_input":{"command":"sed -i s/a/b/ app.py"}}' && ok "sed -i blocked" || bad "sed -i blocked"
denied '{"tool_name":"Bash","tool_input":{"command":"pytest -q 2>&1 | tail -5"}}' && bad "pytest allowed" || ok "pytest allowed"
denied '{"tool_name":"Bash","tool_input":{"command":"python3 app.py > /dev/null"}}' && bad "/dev/null allowed" || ok "/dev/null allowed"
denied '{"tool_name":"Bash","tool_input":{"command":"python3 /x/bin/teach.py hint"}}' && bad "teach cli allowed" || ok "teach cli allowed"
denied '{"tool_name":"Read","tool_input":{"file_path":"app.py"}}' && bad "Read allowed" || ok "Read allowed"
T mode pair >/dev/null
denied '{"tool_name":"Write","tool_input":{"file_path":"app.py"}}' && bad "pair allows Write" || ok "pair allows Write"
T mode learn >/dev/null

T task "fizzbuzz" >/dev/null
T hint | grep -q "LEVEL 1" && ok "hint -> 1" || bad "hint -> 1"
T hint >/dev/null; T hint | grep -q "LEVEL 3" && ok "hint -> 3" || bad "hint -> 3"
T hint | grep -q HOLD && ok "level 4 held without attempts" || bad "level 4 held"
T attempt >/dev/null; T attempt >/dev/null
T hint | grep -q "LEVEL 4" && ok "level 4 after 2 attempts" || bad "level 4 after attempts"
T hint | grep -q HOLD && ok "level 5 held" || bad "level 5 held"
T hint --force | grep -q "LEVEL 5" && ok "force allows 5" || bad "force allows 5"
T concept "loops" fail >/dev/null; T concept "loops" pass >/dev/null
T profile | grep -q '"loops"' && ok "concept recorded" || bad "concept recorded"
TEACH_HOME="$(mktemp -d)" python3 "$ROOT/hooks/session_start.py" | grep -q "start the .roadmap. skill immediately" && ok "session start routes goal to roadmap" || bad "session start routes goal to roadmap"
python3 "$ROOT/hooks/session_start.py" | grep -q "TEACHING HARNESS" && ok "session_start context" || bad "session_start context"
T mode learn >/dev/null
P="$(T diagram "Fork and Exec")"; [ "$P" = ".teach/diagrams/fork-and-exec.html" ] && ok "diagram path" || bad "diagram path ($P)"
mkdir -p "$CLAUDE_PROJECT_DIR/.teach/diagrams"; : > "$CLAUDE_PROJECT_DIR/$P"
P2="$(T diagram "Fork and Exec")"; [ "$P2" = ".teach/diagrams/fork-and-exec.html" ] && bad "diagram uniqueness" || ok "diagram uniqueness"
denied '{"tool_name":"Write","tool_input":{"file_path":"'$CLAUDE_PROJECT_DIR'/.teach/diagrams/fork-and-exec.html"}}' && bad "diagram path writable in learn" || ok "diagram path writable in learn"
T diagram '../../etc/x' | grep -q '^\.teach/diagrams/etc-x' && ok "diagram slug sanitised" || bad "diagram slug sanitised"
python3 "$ROOT/hooks/prompt_reminder.py" | grep -q "diagram" && ok "reminder mentions diagram" || bad "reminder mentions diagram"
[ -f "$ROOT/skills/diagram/template.html" ] && ok "template present" || bad "template present"
python3 "$ROOT/hooks/prompt_reminder.py" | grep -q "learn mode" && ok "prompt reminder (learn)" || bad "prompt reminder (learn)"
T mode off >/dev/null
[ -z "$(python3 "$ROOT/hooks/prompt_reminder.py")" ] && ok "no reminder when off" || bad "no reminder when off"
python3 -c "import json;json.load(open('$ROOT/hooks/hooks.json'));json.load(open('$ROOT/.claude-plugin/marketplace.json'))" && ok "json valid" || bad "json valid"
# ---- quiz
FRESH="$(mktemp -d)"; TEACH_HOME="$FRESH" python3 "$ROOT/bin/teach.py" quiz pick | grep -q "NO HISTORY" && ok "quiz pick: no history" || bad "quiz pick: no history"
T quiz pick | head -1 | grep -q "fizzbuzz" && ok "quiz pick ranks weakest first" || bad "quiz pick ranks weakest first"
T quiz start loops | grep -q "difficulty 2" && ok "quiz start difficulty 2" || bad "quiz start difficulty 2"
T quiz answer pass >/dev/null; T quiz answer pass | grep -q "difficulty 3" && ok "2 passes raise difficulty" || bad "2 passes raise difficulty"
T quiz answer fail | grep -q "difficulty 2" && ok "fail lowers difficulty" || bad "fail lowers difficulty"
T quiz answer partial "pointer arithmetic" | grep -q "pointer arithmetic" && ok "partial recorded w/ concept" || bad "partial recorded"
python3 "$ROOT/hooks/prompt_reminder.py" | grep -q "QUIZ ACTIVE" && ok "reminder: quiz active (even mode off)" || bad "reminder: quiz active"
T quiz end | grep -q "revisit" && ok "quiz end summary" || bad "quiz end summary"
T quiz status | grep -q "no active quiz" && ok "quiz cleared" || bad "quiz cleared"
T quiz answer pass | grep -q "no active quiz" && ok "answer without quiz rejected" || bad "answer without quiz rejected"
T profile | python3 -c "import sys,json;c=json.load(sys.stdin)['concepts']['loops'];sys.exit(0 if c['pass']>=3 else 1)" && ok "quiz results hit profile" || bad "quiz results hit profile"
T mode learn >/dev/null; python3 "$ROOT/hooks/prompt_reminder.py" | grep -q "quiz me" && ok "reminder: quiz trigger" || bad "reminder: quiz trigger"
T mode off >/dev/null
# ---- roadmap + guard CLI robustness
T roadmap status | grep -q "no roadmap yet" && ok "roadmap: none yet" || bad "roadmap: none yet"
T roadmap init "build a shell in C" | grep -q created && ok "roadmap init" || bad "roadmap init"
T profile | grep -q '"onboarded": true' && ok "roadmap init marks onboarded" || bad "roadmap init marks onboarded"
T profile | grep -q "build a shell" && ok "goal copied to profile" || bad "goal copied to profile"
T roadmap add --title "Prompt and echo" --outcome "your program shows a prompt and repeats a line back" --done-when "run it, see a dollar prompt, type hello, see you typed: hello" --concepts "stdin" --first-step "predict why a prompt without newline may not show" | grep -q "ERROR" && ok "rejects concept without description" || bad "rejects concept without description"
T roadmap add --title "Prompt and echo" --outcome "your program shows a prompt and repeats a line back" --done-when "run it, see a dollar prompt, type hello, see you typed: hello" --concepts "stdin | where keyboard input arrives; getline | reads a whole line of text" --first-step "think about how a prompt appears on screen and do some reading" | grep -q "bring something back" && ok "rejects first step with nothing to bring back" || bad "rejects first step with nothing to bring back"
T roadmap add --title "Prompt and echo" --outcome "your program shows a prompt and repeats a line back" --done-when "run it, see a dollar prompt, type hello, see you typed: hello" --concepts "stdin | where keyboard input arrives; getline | reads a whole line of text" --first-step "write getline(&l,&n,stdin); then run it" | grep -q "ERROR" && ok "rejects code in first step" || bad "rejects code in first step"
T roadmap add --title "Prompt and echo" --outcome "your program shows a prompt and repeats a line back" --done-when "run it, see a dollar prompt, type hello, see you typed: hello" --concepts "stdin | where keyboard input arrives; getline | reads a whole line of text" --look-up "man 3 getline" --first-step "predict whether a prompt without a newline shows at once, then test it and tell me what you saw" | grep -q "added milestone 1" && ok "add milestone 1" || bad "add milestone 1"
T roadmap add --title "Run one command" --outcome "type a program name and it runs" --done-when "type ls and see the listing, then the prompt returns" --concepts "process | a running program; exec | replaces the running program with another" --look-up "man 2 execve" --first-step "work out what would happen to your shell program if it ran ls inside itself. What do you expect to see?" | grep -q "added milestone 2" && ok "add milestone 2" || bad "add milestone 2"
[ -f "$CLAUDE_PROJECT_DIR/.teach/ROADMAP.md" ] && grep -q "Prompt and echo" "$CLAUDE_PROJECT_DIR/.teach/ROADMAP.md" && ok "ROADMAP.md rendered" || bad "ROADMAP.md rendered"
T roadmap start 1 | grep -q "milestone 1 active" && ok "start 1" || bad "start 1"
T status | grep -q "M1: Prompt and echo" && ok "start sets task" || bad "start sets task"
T roadmap done 1 | grep -q "NOT YET" && ok "done gated until checked" || bad "done gated until checked"
T quiz pick | grep -q "CURRENT MILESTONE 1" && ok "quiz pick prioritises milestone" || bad "quiz pick prioritises milestone"
T retest clear >/dev/null; T concept stdin pass --d 2 >/dev/null; T concept stdin pass --d 2 --unprompted >/dev/null; T roadmap done 1 | grep -q "milestone 1 done" && ok "done after 1 of 2 concepts passed" || bad "done after check"
T roadmap start 2 >/dev/null; T roadmap done 2 | grep -q "NOT YET" && ok "milestone 2 gated" || bad "milestone 2 gated"
T roadmap done 2 --force | grep -q "complete" && ok "force override" || bad "force override"
T roadmap park "add colours to the prompt" | grep -q parked && T roadmap parked | grep -q colours && ok "park idea" || bad "park idea"
T roadmap edit 2 --title "Run one external command" | grep -q edited && ok "edit milestone" || bad "edit milestone"
T roadmap remove 2 | grep -q removed && ok "remove milestone" || bad "remove milestone"
T roadmap start 1 >/dev/null; T mode learn >/dev/null
python3 "$ROOT/hooks/prompt_reminder.py" | grep -q "ROADMAP" && python3 "$ROOT/hooks/prompt_reminder.py" | grep -q "park" && ok "reminder carries roadmap + drift rule" || bad "reminder roadmap"
python3 "$ROOT/hooks/session_start.py" | grep -q "milestones done" && ok "session start shows progress" || bad "session start progress"
CLI='python3 "'$ROOT'/bin/teach.py"'
denied '{"tool_name":"Bash","tool_input":{"command":"'"python3 \\\"$ROOT/bin/teach.py\\\" roadmap park \\\"make install -> touch files\\\""'"}}' && bad "teach CLI w/ free text allowed" || ok "teach CLI w/ free text allowed"
denied '{"tool_name":"Bash","tool_input":{"command":"python3 teach.py status ; rm -rf x"}}' && ok "chained rm blocked" || bad "chained rm blocked"
denied '{"tool_name":"Bash","tool_input":{"command":"python3 teach.py status > app.c"}}' && ok "teach redirect blocked" || bad "teach redirect blocked"
denied '{"tool_name":"Bash","tool_input":{"command":"python3 other.py hello"}}' && bad "plain python not blocked by teach rule" || ok "plain python not blocked by teach rule"
T mode off >/dev/null
grep -q "^> \*\*First step" "$CLAUDE_PROJECT_DIR/.teach/ROADMAP.md" && ok "ROADMAP.md first step is its own callout" || bad "ROADMAP.md first step callout"
# routing must not depend on onboarding state, and the reminder must be imperative
TH="$(mktemp -d)"; PD="$(mktemp -d)"
CLAUDE_PROJECT_DIR="$PD" TEACH_HOME="$TH" python3 "$ROOT/bin/teach.py" set onboarded true >/dev/null
CLAUDE_PROJECT_DIR="$PD" TEACH_HOME="$TH" python3 "$ROOT/bin/teach.py" mode learn >/dev/null
CLAUDE_PROJECT_DIR="$PD" TEACH_HOME="$TH" python3 "$ROOT/hooks/session_start.py" | grep -q "start the .roadmap. skill immediately" && ok "routing applies even when onboarded" || bad "routing when onboarded"
CLAUDE_PROJECT_DIR="$PD" TEACH_HOME="$TH" python3 "$ROOT/bin/teach.py" mode learn >/dev/null
CLAUDE_PROJECT_DIR="$PD" TEACH_HOME="$TH" python3 "$ROOT/hooks/prompt_reminder.py" | grep -q "do NOT ask whether they want a plan" && ok "reminder: start roadmap, don't ask" || bad "reminder: start roadmap"
T mode status | grep -q "^mode:" && T mode | grep -q "profile file:" && ok "mode status / bare mode show status" || bad "mode status"
T mode bogus | grep -q usage && ok "mode rejects junk" || bad "mode rejects junk"
CLAUDE_PROJECT_DIR="$PD" TEACH_HOME="$TH" python3 "$ROOT/hooks/prompt_reminder.py" | grep -q "AskUserQuestion" && ok "reminder: scoping via single multiple-choice" || bad "reminder: scoping via multiple choice"
grep -q "Never bundle" "$ROOT/skills/roadmap/SKILL.md" && grep -q "bare letters" "$ROOT/skills/roadmap/SKILL.md" && ok "skill: no bundling, no letters" || bad "skill: no bundling"
T roadmap add --title "No lookup here" --outcome "something that is long enough to pass" --done-when "type ls and see the listing, then a prompt" --concepts "thing | a thing that exists in the code" --first-step "think about it carefully and tell me what you decide" | grep -q "look-up" && ok "add requires look-up" || bad "add requires look-up"
T roadmap init "lint test" --force >/dev/null
T roadmap add --title "Vague milestone" --outcome "something that is long enough to pass" --done-when "it works correctly when you try it out" --concepts "a | first concept described well; b | second concept described well; c | third concept described well; d | fourth concept described well; e | fifth concept described well" --look-up "man 3 x" --first-step "tell me which numbers stdin and stdout use as descriptors please" >/dev/null
L="$(T roadmap lint)"
echo "$L" | grep -q "no concrete example" && ok "lint: vague done-when" || bad "lint: vague done-when"
echo "$L" | grep -q "too many" && ok "lint: too many concepts" || bad "lint: too many concepts"
echo "$L" | grep -q "recalling a fact" && ok "lint: recall first step" || bad "lint: recall first step"
T roadmap init "clean" --force >/dev/null
T roadmap add --title "Good milestone" --outcome "type a line and see it repeated" --done-when "run it, type hello, see you typed: hello" --concepts "stdin | where keyboard input arrives" --look-up "man 3 getline" --first-step "predict whether a prompt without a newline shows at once, then try it and tell me what you saw" >/dev/null
T roadmap lint | grep -q "no warnings" && ok "lint: clean milestone passes" || bad "lint: clean milestone passes"
grep -qi "never ask the learner to write" "$ROOT/hooks/prompt_reminder.py" && ok "reminder: plan quality is the agent's job" || bad "reminder: plan quality"
grep -q "Plan quality is YOUR job" "$ROOT/skills/roadmap/SKILL.md" && ok "skill: plan quality is the agent's job" || bad "skill: plan quality"
A="$ROOT/agents/roadmap-reviewer.md"
head -1 "$A" | grep -q '^---$' && grep -q '^name: roadmap-reviewer$' "$A" && grep -q '^description: ' "$A" && ok "reviewer agent frontmatter" || bad "reviewer agent frontmatter"
grep '^tools:' "$A" | grep -qiE 'write|edit|bash' && bad "reviewer must be read-only" || ok "reviewer is read-only (no Write/Edit/Bash)"
grep -q "roadmap-reviewer" "$ROOT/skills/roadmap/SKILL.md" && ok "roadmap skill calls the reviewer" || bad "roadmap skill calls the reviewer"
python3 -c "import json;d=json.load(open('$ROOT/.claude-plugin/plugin.json'));assert 'version' not in d" && ok "no pinned version (updates track commits)" || bad "no pinned version"
# ---- test-out
T roadmap init "testout demo" --force >/dev/null
T roadmap add --title "Alpha topic" --outcome "something that is long enough to pass" --done-when "run it, type hello, see you typed: hello" --concepts "alphaone | first concept described well; alphatwo | second concept described well" --look-up "man 3 x" --first-step "predict what happens when you run it, then try it and tell me what you saw" >/dev/null
T roadmap add --title "Beta topic" --outcome "something that is long enough to pass" --done-when "run it, type hello, see you typed: hello" --concepts "betaone | first concept described well" --look-up "man 3 y" --first-step "predict what happens when you run it, then try it and tell me what you saw" >/dev/null
T quiz start "M1 test-out" --testout | grep -q "TEST-OUT" && ok "quiz --testout starts" || bad "quiz --testout starts"
T quiz answer fail alphaone | grep -q "difficulty 3" && ok "test-out difficulty floor is 3" || bad "test-out floor"
T roadmap skip 1 --demonstrated "ran it" | grep -q "NOT YET" && ok "skip refused without evidence" || bad "skip refused without evidence"
T quiz answer pass alphaone --unprompted >/dev/null; T quiz answer pass alphaone >/dev/null; T quiz answer pass alphatwo --unprompted >/dev/null; T quiz answer pass alphatwo >/dev/null
T roadmap skip 1 | grep -q "demonstrated" && ok "skip needs --demonstrated" || bad "skip needs --demonstrated"
T roadmap skip 1 --demonstrated "ran ./app, typed hello, saw the echo" | grep -q "tested out" && ok "skip succeeds with evidence + demo" || bad "skip succeeds"
T roadmap status | grep -q "\[~\] 1. Alpha topic" && T roadmap status | grep -q "1 tested out" && ok "status shows tested-out" || bad "status shows tested-out"
grep -q "Tested out" "$CLAUDE_PROJECT_DIR/.teach/ROADMAP.md" && ok "ROADMAP.md records test-out" || bad "ROADMAP.md records test-out"
T roadmap skip 1 --demonstrated "again" | grep -q "already skipped" && ok "cannot skip twice" || bad "cannot skip twice"
T roadmap done 1 | grep -q "already skipped" && ok "cannot done a skipped one" || bad "done on skipped"
T roadmap skip 2 --force --demonstrated "insisted" | grep -q "tested out" && ok "force skip works" || bad "force skip"
python3 -c "import json;m=json.load(open('$CLAUDE_PROJECT_DIR/.teach/roadmap.json'))['milestones'];assert m[1]['tested_out']['forced'] and not m[0]['tested_out']['forced']" && ok "forced flag recorded" || bad "forced flag recorded"
T quiz end >/dev/null
# ---- earned levels, retest, spaced review
LP="$(mktemp -d)"; LH="$(mktemp -d)"
L() { CLAUDE_PROJECT_DIR="$LP" TEACH_HOME="$LH" python3 "$ROOT/bin/teach.py" "$@"; }
L mode learn >/dev/null
L concept ptrs pass --d 1 | grep -q "needs" && ok "one pass does not earn a level" || bad "one pass does not earn a level"
L concept ptrs pass --d 1 | grep -q "UNPROMPTED" && ok "two prompted passes still need a cold one" || bad "needs unprompted"
L concept ptrs pass --d 1 --unprompted | grep -q "level 0 -> 1 EARNED" && ok "level earned with 2 passes incl. unprompted" || bad "level earned"
L concept ptrs fail --d 2 | grep -q "reset" && ok "fail resets progress toward next level" || bad "fail resets progress"
L concept ptrs pass --d 2 --unprompted >/dev/null; L concept ptrs pass --d 5 | grep -q "level 1 -> 2" && ok "pass at higher difficulty counts for lower level" || bad "difficulty counts"
L concept edge pass --d 5 --unprompted >/dev/null; L concept edge pass --d 5 | grep -q "level 0 -> 4" && ok "level 5 not granted without --edge" || bad "level 5 needs edge"
L concept edge pass --d 5 --edge >/dev/null; L concept edge pass --d 5 --edge --unprompted | grep -q "level 4 -> 5" && ok "level 5 with edge case" || bad "level 5 with edge"
L quiz start "x" >/dev/null; L quiz answer partial ptrs | grep -q "no level credit" && ok "partial earns nothing" || bad "partial earns nothing"; L quiz end >/dev/null
python3 - <<PY
import json;d=json.load(open("$LH/learner.json"));d["concepts"]["old"]={"pass":3,"fail":0,"last_seen":None,"hints_needed":0};json.dump(d,open("$LH/learner.json","w"))
PY
L profile | python3 -c "import json,sys;d=json.load(sys.stdin)['concepts']['old'];assert d['level']==3 and d['run']==[]" && ok "legacy concept migrated (capped at 3)" || bad "legacy migration"
# hints at rung 3+ require a retest
L task "pointers" >/dev/null; L attempt >/dev/null; L attempt >/dev/null; L attempt >/dev/null
L hint >/dev/null; L hint >/dev/null; L hint | grep -q "RETEST REQUIRED" && ok "rung 3 sets retest" || bad "rung 3 sets retest"
L retest | grep -q PENDING && ok "retest status" || bad "retest status"
L concept fresh pass --d 1 --unprompted | grep -q "NO LEVEL CREDIT" && ok "no credit while retest pending" || bad "no credit while pending"
L concept fresh pass --d 1 --unprompted --retest >/dev/null; L retest | grep -q "no retest" && ok "retest pass clears pending" || bad "retest clears"
# spaced review
python3 - <<PY
import json,time;d=json.load(open("$LH/learner.json"));d["concepts"]["ptrs"]["last_seen"]=time.strftime("%Y-%m-%dT%H:%M:%S",time.localtime(time.time()-20*86400));json.dump(d,open("$LH/learner.json","w"))
PY
CLAUDE_PROJECT_DIR="$LP" TEACH_HOME="$LH" python3 "$ROOT/hooks/session_start.py" | grep -q "REVIEW DUE: ptrs" && ok "session start surfaces due review" || bad "session start review"
L concept ptrs fail --review | grep -q "level 2 -> 1" && ok "failed review lowers level" || bad "failed review lowers level"
# ---- capstone, map, harder/easier
CP="$(mktemp -d)"; CH="$(mktemp -d)"
C() { CLAUDE_PROJECT_DIR="$CP" TEACH_HOME="$CH" python3 "$ROOT/bin/teach.py" "$@"; }
C roadmap init "capstone demo" >/dev/null
C roadmap add --title "Alpha topic" --outcome "something that is long enough to pass" --done-when "run it, type hello, see you typed: hello" --concepts "alphaone | first concept described well" --look-up "man 3 x" --first-step "predict what happens when you run it, then try it and tell me what you saw" >/dev/null
C roadmap capstone start | grep -q "NOT YET" && ok "capstone refused while milestones open" || bad "capstone gated"
C roadmap skip 1 --force --demonstrated "x" | grep -q "Run .roadmap capstone start" && ok "completion points to capstone" || bad "completion points to capstone"
C roadmap capstone start | grep -q "integrative" && ok "capstone starts with plan" || bad "capstone start"
C quiz answer pass alphaone --unprompted >/dev/null
C roadmap capstone finish | grep -q "NOT YET.*integrative" && ok "capstone needs integrative question" || bad "capstone needs integrative"
C quiz answer fail integrative >/dev/null; C roadmap capstone finish | grep -q "needs work" && ok "capstone failing marks weak area" || bad "capstone fail"
C roadmap capstone start >/dev/null; C quiz answer pass alphaone --unprompted >/dev/null; C quiz answer pass integrative --unprompted >/dev/null
C roadmap capstone finish | grep -q "CAPSTONE PASSED" && ok "capstone passes" || bad "capstone pass"
grep -q "Final assessment" "$CP/.teach/ROADMAP.md" && ok "ROADMAP.md records capstone" || bad "ROADMAP.md capstone"
C roadmap start 1 >/dev/null 2>&1; C map | grep -q "alphaone\|Your concepts\|Milestone" && ok "map prints" || bad "map prints"
C quiz start "d" >/dev/null; C quiz harder | grep -q "difficulty now 3" && C quiz easier | grep -q "difficulty now 2" && ok "harder/easier adjust difficulty" || bad "harder/easier"; C quiz end >/dev/null
# ---- opt-in: inactive projects are inert
IP="$(mktemp -d)"; IH="$(mktemp -d)"
IT() { CLAUDE_PROJECT_DIR="$IP" TEACH_HOME="$IH" python3 "$@"; }
echo '{"tool_name":"Write","tool_input":{"file_path":"app.c"}}' | IT "$ROOT/hooks/guard.py" | grep -q deny && bad "inactive project guard allows" || ok "inactive project guard allows"
[ -z "$(IT "$ROOT/hooks/session_start.py")" ] && ok "inactive session_start silent" || bad "inactive session_start silent"
[ -z "$(echo '{}' | IT "$ROOT/hooks/prompt_reminder.py")" ] && ok "inactive reminder silent" || bad "inactive reminder silent"
echo '{"tool_input":{"command":"python3 teach.py status"}}' | IT "$ROOT/hooks/refresh_dashboard.py"
IT "$ROOT/bin/teach.py" status >/dev/null
[ ! -e "$IP/.teach" ] && ok "inactive project: no .teach created" || bad "inactive project: no .teach created"
IT "$ROOT/bin/teach.py" mode learn >/dev/null; [ -f "$IP/.teach/state.json" ] && ok "mode learn activates project" || bad "mode learn activates"
# ---- export + dashboard
IT "$ROOT/bin/teach.py" export | python3 -c "import json,sys;d=json.load(sys.stdin);assert d['schema']==1 and all(k in d for k in ('state','roadmap','concepts','events','harness','quiz','diagrams'));assert d['harness']['guard_samples']" && ok "export schema" || bad "export schema"
echo '{"tool_input":{"command":"python3 x/teach.py concept a fail"}}' | IT "$ROOT/hooks/refresh_dashboard.py"
[ -f "$IP/.teach/dashboard.html" ] && ok "refresh hook writes dashboard" || bad "refresh hook writes dashboard"
grep -Eq "https?://" "$IP/.teach/dashboard.html" && bad "dashboard has external URL" || ok "dashboard self-contained"
IT "$ROOT/bin/teach.py" roadmap init "x</script><b>" >/dev/null; IT "$ROOT/bin/teach.py" dashboard >/dev/null
[ "$(grep -c '</script><b>' "$IP/.teach/dashboard.html")" = 0 ] && ok "dashboard escapes </script>" || bad "dashboard escapes </script>"
# ---- pack / unpack
PA="$(mktemp -d)"; PAH="$(mktemp -d)"; PB="$(mktemp -d)"; PBH="$(mktemp -d)"
A() { CLAUDE_PROJECT_DIR="$PA" TEACH_HOME="$PAH" python3 "$@"; }; B() { CLAUDE_PROJECT_DIR="$PB" TEACH_HOME="$PBH" python3 "$@"; }
A "$ROOT/bin/teach.py" pack 2>&1 | grep -q "No roadmap" && ok "pack without roadmap refused" || bad "pack without roadmap refused"
A "$ROOT/bin/teach.py" roadmap init "learn pointers" >/dev/null
A "$ROOT/bin/teach.py" roadmap add --title "Pointer basics" --outcome "Use a pointer to change a variable" --done-when "Run \`./p\` and it prints 5" --concepts "pointer | an address that holds a value" --first-step "Write down what you think \`int *p\` means. Then compile and print it, which part surprised you?" --look-up "man 3 printf" >/dev/null 2>&1
A "$ROOT/bin/teach.py" concept pointer pass >/dev/null; A "$ROOT/bin/teach.py" concept unrelated fail >/dev/null
A "$ROOT/bin/teach.py" diagram "ptr map" >/dev/null; echo "<h1>d</h1>" > "$PA/.teach/diagrams/ptr-map.html"
PF="$PA/out.pack.json"; A "$ROOT/bin/teach.py" pack "$PF" >/dev/null
python3 -c "import json;d=json.load(open('$PF'));assert d['format']=='teaching-harness-pack' and 'unrelated' not in d['concepts'] and d['diagrams'][0]['html']=='<h1>d</h1>\n'" && ok "pack content (relevant concepts only)" || bad "pack content"
B "$ROOT/bin/teach.py" unpack "$PF" | grep -q "Loaded" && ok "unpack loads" || bad "unpack loads"
[ -f "$PB/.teach/state.json" ] && [ -f "$PB/.teach/diagrams/ptr-map.html" ] && ok "unpack activates + restores diagram" || bad "unpack activates + restores diagram"
python3 -c "import json;d=json.load(open('$PBH/learner.json'));assert 'pointer' in d['concepts'] and 'unrelated' not in d['concepts']" && ok "unpack merges concepts" || bad "unpack merges concepts"
B "$ROOT/bin/teach.py" unpack "$PF" 2>&1 | grep -q "already has a roadmap" && ok "unpack refuses overwrite" || bad "unpack refuses overwrite"
B "$ROOT/bin/teach.py" unpack "$PF" --force >/dev/null; ls "$PB/.teach/backup"/roadmap-*.json >/dev/null 2>&1 && ok "force backs up" || bad "force backs up"
echo '{"format":"x"}' > "$PB/bad.json"; B "$ROOT/bin/teach.py" unpack "$PB/bad.json" 2>&1 | grep -q "Not a valid" && ok "invalid pack rejected" || bad "invalid pack rejected"
python3 - <<PY
import json;d=json.load(open("$PF"));d["diagrams"][0]["file"]="../../evil.html";json.dump(d,open("$PF","w"))
PY
PC="$(mktemp -d)"; CLAUDE_PROJECT_DIR="$PC" TEACH_HOME="$(mktemp -d)" python3 "$ROOT/bin/teach.py" unpack "$PF" >/dev/null
[ ! -e "$PC/evil.html" ] && [ ! -e "$PC/../evil.html" ] && ok "pack path traversal sanitised" || bad "pack path traversal sanitised"
echo "---- $pass passed, $fail failed"; [ $fail -eq 0 ]
