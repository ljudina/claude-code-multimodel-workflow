#!/bin/sh
# Switch the multi-model workflow (planner, reviewer and search subagents, their
# rules, and the project's default model and effort) off or on for every new
# Claude Code session in this checkout.
# Usage: .claude/toggle_workflow.sh [on|off|status]   (no argument = toggle)
#
# Off deletes the workflow files from the working tree, removes the "model" and
# "effortLevel" keys from .claude/settings.json (so your own defaults apply),
# and marks all of them skip-worktree, so git status stays clean and nothing
# can be committed by accident. On clears the mark and restores the committed
# versions from git. Sessions already running keep what they loaded at start.
#
# While off, git refuses a pull, merge, rebase, checkout or reset that changes
# .claude/settings.json ("Your local changes ... would be overwritten", or
# "not uptodate" for a reset). Run `on`, pull, then `off` again. An untracked
# settings.json is left alone.
#
# The mark lives in this checkout's git index only: other clones and
# `git worktree` checkouts are not affected. Editing settings.json needs python3.

set -eu

# Work on the repo this script lives in, whatever the current directory.
cd "$(dirname "$0")"
cd "$(git rev-parse --show-toplevel)"

files=".claude/agents/planner.md
.claude/agents/reviewer.md
.claude/agents/search.md
.claude/rules/multi-model-workflow.md"

settings=.claude/settings.json

# JSON helper for settings.json. Reads the committed (index) version on stdin.
#   has-keys PATH        exit 0 if it has a top-level model or effortLevel key
#   strip SRC OUT        write the index version without those keys to OUT
#   state PATH           print off, drifted, edited, missing or unreadable
#   reinsert PATH        put the index version's keys back into PATH, keeping
#                        every other change (and any value the user set)
settings_py='
import json, os, sys
KEYS = ("model", "effortLevel")
mode, path = sys.argv[1], sys.argv[2]

def dump(d):
    return json.dumps(d, indent=2, ensure_ascii=False) + "\n"

def stripped(d):
    return {k: v for k, v in d.items() if k not in KEYS}

try:
    index = json.loads(sys.stdin.read())
    assert isinstance(index, dict)
except Exception:
    print("unreadable")
    sys.exit(2)

if mode == "has-keys":
    sys.exit(0 if any(k in index for k in KEYS) else 1)

if mode == "strip":
    with open(sys.argv[3], "w") as out:
        out.write(dump(stripped(index)))
    sys.exit(0)

if not os.path.exists(path):
    print("missing")
    sys.exit(0)
try:
    with open(path) as f:
        work = json.loads(f.read())
    assert isinstance(work, dict)
except Exception:
    print("unreadable")
    sys.exit(0 if mode == "state" else 2)

if mode == "state":
    if work == index:
        print("drifted")
    elif work == stripped(index):
        print("off")
    else:
        print("edited")
    sys.exit(0)

if mode == "reinsert":
    merged = {}
    for k in index:
        if k in work:
            merged[k] = work[k]
        elif k in KEYS:
            merged[k] = index[k]
    for k in work:
        merged.setdefault(k, work[k])
    with open(path, "w") as out:
        out.write(dump(merged))
    sys.exit(0)
'

have_python() { command -v python3 >/dev/null 2>&1; }

run_settings_py() {
  git show ":$settings" | python3 -c "$settings_py" "$@"
}

is_flagged() {
  case "$(git ls-files -v -- "$1" | cut -c1)" in S | s) return 0 ;; *) return 1 ;; esac
}

# Prints one of: on, off, drifted (hidden but put back by a merge or reset),
# missing (deleted without being hidden), untracked.
file_state() {
  if ! git ls-files --error-unmatch -- "$1" >/dev/null 2>&1; then
    echo untracked
    return
  fi
  if is_flagged "$1"; then
    if [ -e "$1" ]; then echo drifted; else echo off; fi
  else
    if [ -e "$1" ]; then echo on; else echo missing; fi
  fi
}

# Prints one of: n/a (not tracked, or sets neither key), on, off, drifted
# (the keys are back), edited (other changes made while off), missing,
# unreadable (not valid JSON), no-python.
settings_state() {
  if ! git ls-files --error-unmatch -- "$settings" >/dev/null 2>&1; then
    echo n/a
    return
  fi
  if is_flagged "$settings"; then
    if ! have_python; then
      echo no-python
    else
      run_settings_py state "$settings" || true
    fi
    return
  fi
  if have_python; then
    if run_settings_py has-keys "$settings" >/dev/null; then echo on; else echo n/a; fi
  elif git show ":$settings" | grep -Eq '"(model|effortLevel)"[[:space:]]*:'; then
    echo on
  else
    echo n/a
  fi
}

# Prints on, off or mixed for the whole set.
overall_state() {
  result=""
  for s in $(for f in $files; do file_state "$f"; done) $(settings_state); do
    case "$s" in n/a) continue ;; on | off) ;; *) s=mixed ;; esac
    if [ -z "$result" ]; then
      result=$s
    elif [ "$result" != "$s" ]; then
      result=mixed
    fi
  done
  echo "$result"
}

show_status() {
  state=$(overall_state)
  echo "Multi-model workflow: $state"
  if [ "$state" = mixed ]; then
    for f in $files; do
      echo "  $(file_state "$f")	$f"
    done
    echo "  $(settings_state)	$settings (model, effortLevel)"
  fi
  if [ "$(settings_state)" = off ]; then
    echo "While off, git refuses pulls, checkouts and resets that change $settings: run 'on' first, then 'off' again."
  fi
}

refuse() {
  echo "Refusing: $1" >&2
  exit 1
}

turn_off() {
  # Check everything first so a refusal changes nothing.
  for f in $files; do
    case "$(file_state "$f")" in
      untracked)
        refuse "$f is not committed yet. Commit the workflow files first."
        ;;
      on)
        if ! git diff --quiet HEAD -- "$f" || ! git diff --quiet --cached HEAD -- "$f"; then
          refuse "$f has uncommitted changes. Commit or discard them first."
        fi
        ;;
      drifted)
        # Hidden files do not show in git status, so only delete a copy that
        # matches git's own (one written back by a merge or reset).
        if [ "$(git hash-object -- "$f")" != "$(git rev-parse ":$f")" ]; then
          refuse "$f differs from the committed version. Move it away or run 'on' first."
        fi
        ;;
    esac
  done

  stripped=""
  s=$(settings_state)
  case "$s" in
    on)
      if ! git diff --quiet HEAD -- "$settings" || ! git diff --quiet --cached HEAD -- "$settings"; then
        refuse "$settings has uncommitted changes. Commit or discard them first."
      fi
      ;;
    edited)
      refuse "$settings was changed while the workflow was off. Run 'on' first; the changes then show in git status."
      ;;
    unreadable)
      refuse "$settings is not valid JSON. Run 'on' first and fix it."
      ;;
    no-python)
      refuse "python3 is needed to edit $settings."
      ;;
  esac
  case "$s" in
    on | drifted | missing)
      have_python || refuse "python3 is needed to edit $settings."
      stripped=$(mktemp)
      trap 'rm -f "$stripped"' EXIT
      run_settings_py strip "$settings" "$stripped" >/dev/null ||
        refuse "the committed $settings is not valid JSON."
      ;;
  esac

  for f in $files; do
    git update-index --skip-worktree -- "$f"
    rm -f -- "$f"
  done
  rmdir .claude/agents .claude/rules 2>/dev/null || true
  if [ -n "$stripped" ]; then
    git update-index --skip-worktree -- "$settings"
    cat "$stripped" >"$settings"
  fi
}

turn_on() {
  for f in $files; do
    case "$(file_state "$f")" in
      untracked)
        echo "Skipping $f: it is not tracked by git." >&2
        ;;
      off | missing)
        git update-index --no-skip-worktree -- "$f"
        git checkout -- "$f"
        ;;
      drifted)
        # A merge or reset already wrote the committed version back.
        git update-index --no-skip-worktree -- "$f"
        ;;
    esac
  done

  # Clear the flag before checkout: git cannot check out a skip-worktree path.
  case "$(settings_state)" in
    off | missing)
      git update-index --no-skip-worktree -- "$settings"
      git checkout -- "$settings"
      ;;
    drifted)
      git update-index --no-skip-worktree -- "$settings"
      ;;
    edited)
      git update-index --no-skip-worktree -- "$settings"
      run_settings_py reinsert "$settings" >/dev/null ||
        echo "Could not restore model and effortLevel in $settings; add them back by hand." >&2
      echo "Kept the changes made to $settings while off; see git diff." >&2
      ;;
    unreadable | no-python)
      git update-index --no-skip-worktree -- "$settings"
      echo "Left $settings as it is because it is not valid JSON or python3 is missing." >&2
      echo "Check git diff; 'git checkout -- $settings' restores the committed version." >&2
      ;;
  esac
}

case "${1:-toggle}" in
  status) ;;
  on) turn_on ;;
  off) turn_off ;;
  toggle)
    # Turn on when anything is hidden, otherwise try to turn off (and show
    # why, if off is refused).
    if git ls-files -v -- $files "$settings" | grep -q '^[Ss]'; then turn_on; else turn_off; fi
    ;;
  *)
    echo "Usage: $0 [on|off|status]" >&2
    exit 2
    ;;
esac

show_status
[ "${1:-toggle}" = status ] || echo "Applies to Claude Code sessions started from now on."
