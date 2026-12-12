# Explainer hook

A turn-end hook for a coding agent (today: Claude Code's `Stop`) that hands every finished turn to cheaper "explainer" models.
Each one draws a human-facing visual-explainer (VE) page for that turn, or answers `SKIP`.
Status: **pilot POC since 2026-11-14, live on one machine.** Why it is shaped this way, mistakes, open items: [docs/HISTORY.md](docs/HISTORY.md). Proposals under review: [docs/proposals/](docs/proposals/).

## Why use it

- **Each finished turn becomes a page you can read** (or a SKIP when there is nothing to show), drawn with visual-explainer (VE), while the main agent does no extra work: the hand-off costs it zero tokens and no context (the hook takes the reply from `last_assistant_message` and the prompt from the transcript on disk).
- **The main agent spends nothing on the pages.** A separate, cheaper model draws them, so the main agent's tokens and quota go to the work itself.
- **A testbed for instruction changes.** Several models and effort levels explain the same real turns side by side (one line each in the models file; `stats.sh` compares them), so after a change to the explainer's instructions (`contract.md`, the VE docs) you see how each model and effort handles it.
- **The explainer has one job:** help the user understand the latest turn, quickly, with one VE page.

What no similar project combined when this started: one persistent explainer conversation per session, a semantic SKIP, and an explainer on a different, cheaper model.

## How it works

```
main turn ends
  └─ Claude Code runs the Stop hook: hook/explain.sh   (stdin JSON: last_assistant_message, transcript_path, cwd)
       foreground: save stdin to in.XXXXXX, detach (`setsid -f`; perl on macOS), exit 0 (Claude never waits)
       background:
         1. prompt = last real user prompt from the transcript (compact summaries skipped) + mid-turn messages (queued_command attachments)
         2. free filter: prompt < 5 chars, or a slash command → stop
         3. if the transcript has a new compact summary, append it once as "## compact <uuid>" (this starts a new segment)
         4. mask key-like strings → append "## turn-<ts>-<pid>" entry to logs/<session_id>.md (under a lock on .lock)
         5. for each model line, in parallel, each in a fresh pi session (its own run file), in the box, on a fresh copy of pi-agent/:
              pi -p [--model <m>] --tools write --no-context-files --agent-dir <scratch>/pi-agent --no-extensions --session runs/<id>-<tag>.jsonl \
                 --system-prompt <contract.md: the data dir's, else hook's> --no-skills --append-system-prompt <doc path=…> × 4 (VE SKILL.md + style-guide, kit, motion) \
                 < "<log>the log segment up to this entry</log>" + "Entry: ## <id>" + "Page source: …"
                 (the log holds the whole segment: from the session start or the latest compact summary, with a → page: line per page made)
              → the model calls write once: $VISUAL_EXPLAINER_OUTPUT_DIR/<id>-<tag>.src.html, or replies SKIP (no tool call)
              → the script renders: node kit/render.mjs <src>, whose visual check (headless Chromium) flags overlapping, overflowing, or tiny labels (at 1280px only: VISUAL_EXPLAINER_WIDTHS=1280)
              → if render fails: its ✗ lines go to run.log ("first render …"), ONE repair round in the same session (tools write,edit), render again
              → the first line's page opens once (xdg-open, on WSL the wslview wrapper; `open` on macOS), the other lines only log; "→ page: <file> | <title>" goes into the session log
```

## Where things live

- **Code:** this `hook/` dir of the `visual-explainer-hook` fork. Fork upkeep and new-machine setup: [docs/README-DOWNSTREAM.md](docs/README-DOWNSTREAM.md).
- **VE:** this fork's `plugins/visual-explainer` (upstream plus the lines listed in the ledger).
- **Runtime data:** `${XDG_STATE_HOME:-~/.local/state}/visual-explainer-hook`. It holds conversations, so it stays outside this public repo, and off `/tmp` (its cleanup would delete the models file and the logs).
- **Pages:** `$VISUAL_EXPLAINER_OUTPUT_DIR`, upstream's output variable; default `~/.agents/diagrams`.
- **This machine:** `~/.claude/settings.json` → `hooks.Stop` runs `hook/explain.sh` here, and its `env` sets `VISUAL_EXPLAINER_OUTPUT_DIR=/tmp/ve`. Edits here go live at once, for every session in every project.

## Files

| Path | What |
|---|---|
| `explain.sh` | The hook: the flow and its invariants, in about 30 lines. |
| `lib/platform.sh` | The only Linux/macOS differences: detach, lock, open a page, the box. |
| `lib/config.sh` | Everything a user sets, with defaults (below). |
| `lib/log.sh` | Hook JSON + transcript → the session log. |
| `lib/explainer.sh` | One model line: pi in the box → render → repair → page. |
| `setup.sh` | First-time setup: checks the tools, makes `pi-agent/`, prints the settings to add. Never edits `~/.claude/settings.json`. |
| `contract.md` | The explainer's system prompt. It replaces pi's default coding-assistant prompt, whose "inspect files" role made explainers wander. |
| `test.sh` | Self-check with a stub `pi` (no model calls). Must print `all passed` after every edit to `explain.sh` or `lib/`. Each invariant and constraint in the code has a check here. |
| `status.sh [N]` | The last N runs: time, effort, steps, step-1 cache, reply, files written. `⏳ running (or died)` marks an unfinished run. |
| `stats.sh [since] [until]` | Per-model scoreboard from `runs/` and the pages: runs, pages, SKIP, failed, repaired, time to a page, steps. |
| data `logs/<session_id>.md` | Append-only log per Claude session: masked prompt + reply per turn, `## compact` summaries, `→ page:` markers. |
| data `runs/<id>-<tag>.jsonl` | Each run's own pi session (fresh every run), read by `status.sh` / `stats.sh`. After the run its log message keeps only `<log> lines A-B of <logs file> </log>`, not a copy of the log. |
| data `run.log`, `usage.log` | One result line per run with render output; one usage JSON line per run. |
| data `in.XXXXXX` | Hook stdin while a run is in flight; a leftover file means a run is still going or crashed. |
| data `models` | The lineup (below). |
| data `contract.md` | Optional: your instructions for the explainer, in place of `hook/contract.md`. |
| data `pi-agent/` | The explainer's pi profile (`--agent-dir`): `models.json` (providers; keys fetched by `creds`; DeepSeek off → none), `settings.json` (its `defaultProvider`/`defaultModel` run when there is no `models` file), `auth.json` (API keys only), and `models-store.json`, a symlink to the main pi catalog so new models appear. Nothing else in `~/.pi/agent` reaches the explainer. |
| `$VISUAL_EXPLAINER_OUTPUT_DIR/turn-*-<tag>.html` | Output pages. |

## Models (`models` in the data dir)

One `<tag> <model>:<effort> [runner...]` per line, `#` for comments; retired models stay as comments with their numbers. All lines run in parallel and `stats.sh` compares them by tag; the first line's page opens. No file = one line, `default`, on the profile's default model.

- A new model or effort gets a new tag, `<model>-<effort letter>` (`ds4.1f-l`, `g3.8f-m`), because `stats.sh` compares by tag.
- Every line runs in the hook's own pi profile, `pi-agent/` in the data dir (HISTORY decision 25), so a pi line needs no runner. Keys: API keys in `auth.json` (setup.sh copies them), or `!command` keys in `models.json` (this machine: `creds`).
- Speed comes from thinking volume, not model size: thinking off made `m3` usable (first A/B test, 2026-11-14; HISTORY decision 1).

## Commands

```bash
hook/status.sh 6                               # the last 6 runs
hook/stats.sh                                  # per-model scoreboard
hook/test.sh                                   # self-check, must print "all passed"
ls -t "$VISUAL_EXPLAINER_OUTPUT_DIR"/turn-*.html | head   # latest pages
```

**Turn it off:** remove the `explain.sh` entry from `~/.claude/settings.json` (`hooks.Stop`). **Remove every trace:** also delete the data dir and `$VISUAL_EXPLAINER_OUTPUT_DIR/turn-*`.

## Mechanics that matter

- **A fresh pi session every run** (HISTORY decision 28): the message is the whole log segment, which only grows, so the previous request is a prefix of the next one and the provider's prefix cache hits; the explainer never sees its own earlier page sources (it copied them), only their `→ page:` lines. The varying text (entry id, page path) goes last.
- **pi gotchas:** a session file needs a header to open; cwd goes into the system prompt, so the hook runs from the data dir; `--no-context-files` keeps any CLAUDE.md/AGENTS.md out; a contract or doc edit applies from the next run; `--agent-dir pi-agent` plus `--no-extensions` keep the user's `~/.pi/agent` out (a package there once put its rules into the explainer's system prompt), and both are needed: pi's built-in extensions ship in the binary, not in the profile.
- **Take the reply from `last_assistant_message`,** never from the transcript, which can still hold the previous turn at Stop time.
- **Tools `write` (plus `edit` in the repair round), never `read` or bash, inside a box (Linux: bwrap; macOS: sandbox-exec):** the log is untrusted input, so the explainer cannot run or read anything. It can write only to the page dir, its run files (`runs/`) and a scratch dir that is its TMPDIR and holds a fresh copy of `pi-agent/` for each pi call (pi writes lock files there). The rest is read-only on both OSes, and no tty is writable. A page dir that nests with the data dir, `~/.pi` or this repo is refused (its code runs unboxed), and with no box no explainer runs (fail closed). The scratch dir is named after its run's pid and removed at the end of the run; the next run removes any whose pid is gone (a killed run).
- **Masking** is regex only (sk-, gh tokens, xox, AKIA, AIza, 40+ char base64/hex): a shortcut; upgrade to gitleaks if turns carry secrets.

## Known limits

- `last_assistant_message` holds only the main agent's **last** text block; text written between tool calls is lost.
- Different sessions run in parallel: a burst of quick turns starts one pi process per model line per session, and tabs can open out of order.
- A turn started by a background-task notification is logged with the `<task-notification>` text as its prompt; every `claude -p` run also fires the hook.
- A problem can survive the one repair round. A source error leaves only `.src.html` and no page; a visual `✗` still writes the page (and opens it, on the models file's first line).
- `status.sh` and `stats.sh` cannot tell a still-running run from a dead one (`stats.sh` counts both as running); `runs/` and `logs/` grow without pruning.
