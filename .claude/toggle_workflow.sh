#!/bin/sh
# Switch the multi-model workflow (planner, reviewer and search subagents plus
# their rules) off or on for every new Claude Code session in this checkout.
# Usage: .claude/toggle_workflow.sh [on|off|status]   (no argument = toggle)
#
# Off deletes the workflow files from the working tree and marks them
# skip-worktree, so git status stays clean and the deletion cannot be committed
# by accident. On clears the mark and restores the committed version from git.
# Sessions already running keep what they loaded at start.
#
# The mark lives in this checkout's git index only: other clones and
# `git worktree` checkouts are not affected.

set -eu

# Work on the repo this script lives in, whatever the current directory.
cd "$(dirname "$0")"
cd "$(git rev-parse --show-toplevel)"

files=".claude/agents/planner.md
.claude/agents/reviewer.md
.claude/agents/search.md
.claude/rules/multi-model-workflow.md"

# Prints one of: on, off, drifted (hidden but put back by a merge or reset),
# missing (deleted without being hidden), untracked.
file_state() {
  if ! git ls-files --error-unmatch -- "$1" >/dev/null 2>&1; then
    echo untracked
    return
  fi
  # git ls-files -v marks skip-worktree entries with "S".
  flag=$(git ls-files -v -- "$1" | cut -c1)
  if [ "$flag" = S ] || [ "$flag" = s ]; then
    if [ -e "$1" ]; then echo drifted; else echo off; fi
  else
    if [ -e "$1" ]; then echo on; else echo missing; fi
  fi
}

# Prints on, off or mixed for the whole set.
overall_state() {
  result=""
  for f in $files; do
    s=$(file_state "$f")
    case "$s" in on | off) ;; *) s=mixed ;; esac
    if [ -z "$result" ]; then
      result=$s
    elif [ "$result" != "$s" ]; then
      result=mixed
    fi
  done
  echo "$result"
}

show_status() {
  echo "Multi-model workflow: $(overall_state)"
  if [ "$(overall_state)" = mixed ]; then
    for f in $files; do
      echo "  $(file_state "$f")	$f"
    done
  fi
}

turn_off() {
  # Check everything first so a refusal changes nothing.
  for f in $files; do
    case "$(file_state "$f")" in
      untracked)
        echo "Refusing: $f is not committed yet. Commit the workflow files first." >&2
        exit 1
        ;;
      on)
        if ! git diff --quiet HEAD -- "$f" || ! git diff --quiet --cached HEAD -- "$f"; then
          echo "Refusing: $f has uncommitted changes. Commit or discard them first." >&2
          exit 1
        fi
        ;;
      drifted)
        # Hidden files do not show in git status, so only delete a copy that
        # matches git's own (one written back by a merge or reset).
        if [ "$(git hash-object -- "$f")" != "$(git rev-parse ":$f")" ]; then
          echo "Refusing: $f differs from the committed version. Move it away or run 'on' first." >&2
          exit 1
        fi
        ;;
    esac
  done
  for f in $files; do
    git update-index --skip-worktree -- "$f"
    rm -f -- "$f"
  done
  rmdir .claude/agents .claude/rules 2>/dev/null || true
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
}

case "${1:-toggle}" in
  status) ;;
  on) turn_on ;;
  off) turn_off ;;
  toggle)
    # Turn on when anything is hidden, otherwise try to turn off (and show
    # why, if off is refused).
    if git ls-files -v -- $files | grep -q '^[Ss]'; then turn_on; else turn_off; fi
    ;;
  *)
    echo "Usage: $0 [on|off|status]" >&2
    exit 2
    ;;
esac

show_status
[ "${1:-toggle}" = status ] || echo "Applies to Claude Code sessions started from now on."
