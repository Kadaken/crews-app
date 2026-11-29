# Codex / Gemini Permission-Gating Spike — Findings

> **Historical design note — superseded.** Do not follow the old bypass/yolo
> recommendation below. The current beta defaults Codex to `workspace-write`
> and Gemini to its default approval mode; bypass is an explicit unsafe opt-in.

Spike for `CREWS_TERMINAL_REPLACEMENT_PLAN.md` **Part 5b**: can Codex and Gemini
get interactive approval gating the way Claude does (shipped in v2.10.1)?
Ground-truthed against the installed binaries on 2026-07-04 (codex-cli 0.142.5,
gemini 0.49.0).

**Verdict: do NOT ship PTY-scraped gating. It is technically possible for Codex
but too fragile to trust; Gemini can't even be tested. Keep the current honest
posture (explicit bypass + a clear in-turn UI disclosure).**

## Why Claude's approach doesn't transfer

Claude gets real gating for free because `claude -p` speaks a stream-json
`control_request`/`control_response` protocol over the same stdin/stdout channel
(that's what v2.10.1 uses). Codex and Gemini have **no equivalent structured
protocol in their non-interactive modes**, confirmed empirically:

- **`codex exec` rejects `-a/--ask-for-approval`** — `codex exec -a x` →
  `error: unexpected argument '-a' found`. Approval flags exist only on the
  interactive TUI (`codex` with no subcommand), not on `exec`. Codex's own help
  says: *"Prefer `on-request` for interactive runs or `never` for
  non-interactive runs."* So `exec` (what Crews uses) has no approval channel.
- **Gemini `-p` (headless) has `--approval-mode default` ("prompt for
  approval")** but a headless run has nowhere to render a prompt. And it's moot:
  **Gemini is unauthenticated on this machine** (no oauth/creds in `~/.gemini`);
  re-auth needs interactive OAuth, out of scope. Gemini gating is doubly blocked.

So the ONLY path to interactive gating for either is to run the **interactive
TUI in a persistent PTY and screen-scrape the approval prompts**, injecting
keystrokes — exactly what the plan flagged as "fragile, real work."

## What the PTY spike proved (Codex)

A multi-stage PTY driver (`scratchpad/codex_pty_spike2.py`) drove the real
`~/.npm-global/bin/codex` TUI **end-to-end**: navigated the onboarding
"trust this directory?" prompt, submitted a seeded prompt, reached the actual
command-approval prompt, injected Enter to approve, and **the command ran**
(the marker file was created). So it *can* work. The captured approval prompt:

```
Would you like to run the following command?
$ touch …/marker.txt
› 1. Yes, proceed (y)
  2. Yes, and don't ask again for commands that start with `touch …` (p)
  3. No, and tell Codex what to do differently (esc)
Press enter to confirm or esc to cancel
```

Approve = Enter or `y`; approve-and-remember = `p`; deny = `esc`.

## Why it's not worth shipping (the fragility, with evidence)

The same run showed exactly why this is a maintenance trap:

1. **No structured signal.** You are pattern-matching English prose
   ("Would you like to run the following command?", "1. Yes, proceed") out of a
   raw byte stream — there is no event telling you an approval is pending.
2. **The stream is a full-screen ratatui redraw**, not linear text. The capture
   was littered with spinner-animation frames and cursor-style escapes
   (`…[0 q [0 q W o [0 q [0 q o r [0 q…` = the word "Working" repainted
   char-by-char). A naive ANSI strip does **not** fully clean it; robust parsing
   would mean tracking a virtual terminal grid.
3. **Version-coupled.** Detection depends on the exact wording and the 3-option
   menu layout. Any codex TUI update can change the phrasing/keys and the
   scraper breaks **silently** — the worst failure mode, because a user would
   still trust a gate that has quietly stopped gating.
4. **Multi-step TUI state** (trust prompt, then approval, then possibly more)
   must be modeled and navigated, per session, in a PTY.
5. **Gemini is untestable** here (unauthenticated), so half the feature can't
   even be validated.

A gate that looks like it works but silently fails on the next `codex` release
is worse than an honest "this agent runs with approvals bypassed" disclosure.

## Recommendation

- **Ship nothing from this spike.** Keep codex/gemini on explicit bypass with
  the clear in-turn UI disclosure already shipped (v2.10.1). That is the honest,
  robust posture.
- **The robust alternative for Codex is OS-level sandboxing, not scraping.**
  `codex exec` accepts `-s/--sandbox <read-only|workspace-write|
  danger-full-access>`. Crews currently passes
  `--dangerously-bypass-approvals-and-sandbox`; switching to `-s workspace-write`
  would let the agent edit the project but not the wider system, enforced by the
  OS with **no prompts and no scraping**. This is a real, durable safety knob —
  but it changes agent capabilities, so it should be an explicit user opt-in
  (a per-agent "sandbox" setting), not a silent default. Flagged as a decision,
  not implemented here.
- **Revisit only if** Codex/Gemini ship a headless approval protocol (a
  `control_request`-style channel on `exec`/`-p`). At that point it becomes the
  cheap bucket-(b) work Claude already got, and is worth doing.

## Reproduction

- `scratchpad/codex_pty_spike2.py` — the working end-to-end PTY driver + capture.
- `codex exec -a x` — shows `exec` rejects the approval flag.
- `ls ~/.gemini` — shows no oauth credentials (unauthenticated).
