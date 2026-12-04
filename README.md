# Claude Code multi-model workflow

A small Claude Code configuration that gives each part of a coding task to the model suited to it: Sonnet searches the codebase, Opus writes the code, and Fable checks the plan and reviews the result in fresh context.

It consists of three subagent definitions, one short rules file and one settings file. Nothing is installed and no code runs in your project.

## How it works

```mermaid
flowchart TD
    T[Task] --> Q{Trivial change?}
    Q -- yes --> I1[Opus implements] --> D[Done]
    Q -- no --> P[Opus drafts a plan]
    P --> PL["planner (Fable) checks the plan once"]
    PL --> I2[Opus implements]
    I2 --> RV["reviewer (Fable) reads the plan and the diff, runs the tests"]
    RV -- REJECT --> I2
    RV -- APPROVE --> D
```

The main session runs on Opus at high effort and does the work. It hands specific steps to three subagents, each of which starts with an empty context and returns only its conclusion:

| Agent | Model | Tools | When it runs |
|---|---|---|---|
| `search` | Sonnet, medium effort | Read, Glob, Grep | Broad searches: more than about three queries, or several files to read |
| `planner` | Fable, medium effort | Read, Glob, Grep, Bash | Once, before a plan for a non-trivial change is locked |
| `reviewer` | Fable, medium effort | Read, Grep, Glob, Bash | Before non-trivial work is called done, and after the same error has occurred twice |

A change counts as trivial when it touches one file, is under about 30 lines, and does not change behaviour or interfaces. Trivial changes skip the planner and the reviewer.

The reasoning behind each rule, and token measurements from a test run, are in [docs/design.md](docs/design.md).

## What is in the repository

| Path | Purpose |
|---|---|
| `.claude/agents/search.md` | The search subagent |
| `.claude/agents/planner.md` | The planner subagent |
| `.claude/agents/reviewer.md` | The reviewer subagent |
| `.claude/settings.json` | Sets the main session to Opus at high effort for the project |
| `.claude/rules/multi-model-workflow.md` | The rules that tell the main session when to use each agent |
| `.claude/models.py` | Optional script that shows which model each agent used and how many tokens it consumed |
| `.claude/solo.sh` | Optional script that runs a session with the workflow's subagents disabled, so the main model does their work |
| `.claude/toggle_workflow.sh` | Optional script that switches the workflow off or on for every new session in a checkout |

## Requirements

- Claude Code. The setup was built and tested on version 2.1.319; it relies on the `fable` model alias, the `effort` field in subagent frontmatter and the `effortLevel` setting.
- An account with access to Sonnet, Opus and Fable. Without Fable access, set `model: opus` in `planner.md` and `reviewer.md`.
- A git repository in your project. The reviewer reads the change with `git diff`.
- Python 3, only for the optional usage script and for `toggle_workflow.sh`, which uses it to edit `.claude/settings.json`.

## Install in a project

Clone this repository, then run the following from the root of your own project, replacing `<clone>` with the path to the clone:

```sh
mkdir -p .claude/agents .claude/rules
cp <clone>/.claude/agents/*.md .claude/agents/
cp <clone>/.claude/rules/multi-model-workflow.md .claude/rules/
cp <clone>/.claude/models.py <clone>/.claude/solo.sh <clone>/.claude/toggle_workflow.sh .claude/
```

The rules live in their own file under `.claude/rules/`, which Claude Code loads at session start alongside `CLAUDE.md`. Your project's `CLAUDE.md` is left untouched.

Then set the main model and its effort level. If your project has no `.claude/settings.json`, copy the one from this repository. If it has one, add these keys to it:

```json
{
  "model": "opus",
  "effortLevel": "high"
}
```

Commit the new files, including `.claude/settings.json`. `toggle_workflow.sh` restores the workflow from git, so it refuses to switch off until the agent files and the rules file are committed. It leaves an untracked `settings.json` alone, so with that file uncommitted, off would keep the session on Opus. If your project ignores `.claude/` in `.gitignore`, add exceptions for `.claude/agents/`, `.claude/rules/` and `.claude/settings.json`.

Restart Claude Code in the project. Subagents, rules and settings are loaded when a session starts, so a running session will not see the new files.

**Upgrading from an earlier version**, which appended the rules to `CLAUDE.md`: copy the rules file as above and delete the "Multi-model workflow" section from your `CLAUDE.md`. Removing it is required. Otherwise the rules load twice, and switching the workflow off with `toggle_workflow.sh` removes the agents while `CLAUDE.md` still tells the model to use them.

To use the workflow in every project, put the agent files in `~/.claude/agents/`, the rules file in `~/.claude/rules/`, and the two settings in `~/.claude/settings.json`. To run `solo.sh` from anywhere, copy it to a directory on your `PATH`. `toggle_workflow.sh` works only on files tracked in a project's git repository, so it does not apply to a global install.

## Check that it works

After restarting, the startup banner should say the model comes from `.claude/settings.json`, and `/agents` should list `search`, `planner` and `reviewer`.

For an end-to-end check, give Claude a small task that touches several files, then run the usage script from the project root:

```sh
python3 .claude/models.py
```

A working setup prints one line per agent with the model it ran on:

```
session e4381898
  main       claude-opus-5-5       12 req    581,253 in (95% cached)    5,183 out
  planner    claude-fable-5-1       2 req     12,867 in (43% cached)    4,055 out
  reviewer   claude-fable-5-1       3 req     23,123 in (72% cached)    1,945 out
  search     claude-sonnet-5-5      2 req     11,843 in (44% cached)      657 out
```

[docs/testing.md](docs/testing.md) has the full walk-through: the test prompts, what to expect from each, and what to do when a step does not behave as described.

## Customise

- **The trivial-change threshold** is one line in `.claude/rules/multi-model-workflow.md`. Raise it if the reviewer runs on changes you consider routine; lower it if unreviewed changes cause problems.
- **Models** are the `model:` line in each agent file. Accepted values are `sonnet`, `opus`, `haiku`, `fable`, a full model ID, or `inherit`.
- **Effort** is set in two places: `effortLevel` in `.claude/settings.json` for the main session (`high`), and the `effort:` line in each agent file (`medium` for all three). The key names differ, and `effort` in `settings.json` is not read. Raise the reviewer's level if it misses bugs; its runs are short, so the extra cost is small. Not every model accepts every level, for example `xhigh`.
- **Test commands.** Add your project's test, lint and type-check commands to `CLAUDE.md`. The main session and the reviewer both read it, and a reviewer that can run the tests catches more than one that only reads the diff.

## Run on a single model

The workflow can be switched off for one session without changing any files. From the project root:

```sh
.claude/solo.sh fable
```

This starts a session where Fable does the search, planning and review that the workflow agents would do. With no arguments it uses Opus. Anything after the model name goes to `claude`, so `.claude/solo.sh sonnet -p "fix the failing test"` also works. The model name is required when other arguments follow, because the first argument is always read as the model.

`--disallowedTools` blocks the three workflow agents by name (`Agent(planner),Agent(reviewer),Agent(search)`), and the appended prompt stops the model following rules it can no longer carry out. Built-in subagents such as Explore and general-purpose stay available, and some of them run on their own model, so the session is single-model only for the work the workflow agents would have done. The agent files stay in place; only the solo session is blocked from starting them. Use `--model` rather than `/model` for this, because `/model` saves the choice to your user settings.

To disable a different set of agents, edit the list in `solo.sh`. It names only this workflow's agents, so any other custom agents, in the project or in `~/.claude/agents/`, stay enabled in solo mode; add them to the list if they should be off too. If an agent in `.claude/agents/` is added or renamed, update the list to match. The same rule works in settings as `"permissions": { "deny": ["Agent(planner)"] }`, but there it applies to every session, not just solo ones. Put it in `.claude/settings.local.json` for a personal override rather than in the checked-in `.claude/settings.json`.

The cost is the independent review: the model that wrote the code is also the one checking it.

Start solo sessions fresh rather than resuming across modes. A conversation keeps the system prompt from its first request until it is compacted, so `solo.sh fable --resume <id>` on a normal session disables the workflow agents but leaves out the solo instructions, and resuming a solo session with plain `claude` keeps them.

To keep the workflow but run every agent on one model, override the agent files for the session. `_FORCE` is needed because the `model:` line in an agent file otherwise wins. It requires Claude Code 2.1.257 or later:

```sh
CLAUDE_CODE_SUBAGENT_MODEL=opus CLAUDE_CODE_SUBAGENT_MODEL_FORCE=1 claude --model opus
```

## Switch the workflow off

`solo.sh` turns the workflow off for one session. To turn it off for every session until you turn it back on, run from anywhere in the project:

```sh
.claude/toggle_workflow.sh          # switch to the other state
.claude/toggle_workflow.sh off      # or: on, status
```

Off deletes the three agent files and the rules file from the working tree, and removes the `model` and `effortLevel` keys from `.claude/settings.json` so your own default model and effort apply. It marks all of these `skip-worktree` in git, so `git status` stays clean and nothing can be committed by accident. On clears the mark and restores the committed versions with `git checkout`. Sessions started afterwards see the change; running sessions keep what they loaded at start.

- **Nothing uncommitted is lost.** Off refuses, and changes nothing, while an agent or rules file is untracked, or while any of the files has staged or unstaged changes. Commit or discard the changes first.
- **Settings edited while off are kept.** If you change `.claude/settings.json` while the workflow is off, for example to add a hook, `status` reports it as `edited` and off refuses. On puts the two keys back into your edited file, and your change then shows in `git status`. A value you set yourself for `model` or `effortLevel` is not overwritten.
- **Pulls that change `settings.json` are refused while off.** Git sees the edited file as a local change it cannot show you: a pull, merge, rebase, checkout or `reset --hard` that changes `.claude/settings.json` stops with "Your local changes to the following files would be overwritten" (a reset says the entry is "not uptodate"), and `git stash` finds nothing to save. Run `on`, pull, then `off` again. `status` prints this hint while the settings are off.
- **Projects that don't set the model are unaffected.** If `.claude/settings.json` is missing, untracked or sets neither key, the toggle leaves it alone.
- **Git can bring a hidden agent or rules file back.** A pull, merge, rebase or branch checkout that changes one of them writes it back to disk while it is still hidden from `git status`. `status` then reports it as `drifted`. Run `off` to hide it again or `on` to switch fully on. Off refuses a drifted file whose content differs from git's copy.
- **It affects one checkout.** The mark lives in that checkout's git index. Other clones and `git worktree` checkouts, including the ones Claude Code creates for worktree sessions, keep the workflow on.
- **Seeing what is hidden.** `git ls-files -v .claude` marks hidden files with `S`.
- **Shell prompts may disagree with git.** Prompts that read the repository without git, such as powerlevel10k with its default gitstatus backend, count the hidden files as deleted (for example `!4`) while `git status` is clean. In powerlevel10k, `typeset -g POWERLEVEL9K_DISABLE_GITSTATUS=true` in `~/.p10k.zsh` makes the prompt use git and agree with it, at some cost in speed.

Use `solo.sh` for a single session and `toggle_workflow.sh` for longer stretches. In both cases the main model does the work the workflow agents would have done, and there is no independent review.

## Limitations

- The rules are instructions to the model, not enforcement. The main session decides when a change is trivial and when a search is broad enough to delegate.
- In a small project the main session often does a search itself, as the rules tell it to. A missing `search` line in the script output is not a failure.
- `.claude/models.py` reads Claude Code's session transcripts under `~/.claude/projects/`. That format is not a documented interface and may change between versions.
- The token figures in this repository come from one small test session. They show where tokens went in that run; they are not a benchmark.

## License

MIT. See [LICENSE](LICENSE).
