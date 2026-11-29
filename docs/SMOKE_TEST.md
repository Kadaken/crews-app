# Manual Smoke-Test Checklist

Use this checklist after an install or visible UI change. It is designed for a
non-coder. Stop when something fails and record what you clicked, what you
expected, and what happened instead.

## Before You Start

1. Close any agent turn that is actively working.
2. Run or ask someone to run:

   ```bash
   bash install.sh
   crews-next
   ```

3. Confirm the app window opens.

## Basic App Launch

- [ ] The Crews Next window opens.
- [ ] The left sidebar is visible.
- [ ] The project picker shows a folder path.
- [ ] The agent tabs show Claude, Codex, Antigravity,
  Gemini CLI — API key / Enterprise, and Ollama.
- [ ] The session list loads without a blank or frozen screen.
- [ ] The main chat area shows the selected session.

## Sidebar And Sessions

- [ ] Search filters the session list.
- [ ] Switching between Claude, Codex, Antigravity,
  Gemini CLI — API key / Enterprise, and Ollama changes the session list.
- [ ] Clicking a session opens it in the main area.
- [ ] The selected session row has a clear selected outline.
- [ ] The pencil button can rename a session.
- [ ] The trash button opens a small "Are you sure?" confirmation.
- [ ] The X cancels delete.
- [ ] The check confirms delete only when you intentionally choose it.
- [ ] Orange/red session dots appear only for high context usage, not for "done" or
  "working" state.

## Chat

- [ ] Sending a harmless message creates a user bubble and an assistant bubble.
- [ ] The assistant answer is readable and not one long process paragraph.
- [ ] If the assistant reports status, it uses **Needed**, **Done**, and **Left**
  sections.
- [ ] The context bar appears when the selected client reports context usage.
- [ ] The Stop button appears while a turn is running.
- [ ] After a turn finishes, the status line says completed or otherwise clearly
  explains the problem.

Harmless prompt to use:

```text
Reply with one sentence saying which agent you are.
```

## Work Log

- [ ] Open the Work Log tab.
- [ ] Tool activity appears there instead of being dumped into chat.
- [ ] Tool rows use readable labels such as `TOOL`, not confusing generic labels
  for normal tool actions.
- [ ] The jump-to-bottom button moves to the newest work-log entry.

## Attachments

- [ ] Click the attachment button.
- [ ] Pick a small text file or image.
- [ ] The attachment appears before sending.
- [ ] Sending the message preserves the attachment on the user message.
- [ ] Clear/remove attachment works before sending.

## Queue

- [ ] While a turn is running, type a second prompt.
- [ ] Queue controls appear instead of silently losing the prompt.
- [ ] The queued prompt can be reviewed or removed.
- [ ] Your typed draft is not lost if sending fails.

## Terminal

- [ ] Open the Terminal tab.
- [ ] The terminal area renders.
- [ ] Type a harmless command:

  ```bash
  pwd
  ```

- [ ] Output appears.
- [ ] Returning to Conversation does not break the chat.

## Window Placement

- [ ] Move the app window to the screen and position you prefer.
- [ ] Close the app normally.
- [ ] Reopen it.
- [ ] It reopens on the same screen or close enough to the previous position.

## Local Data

- [ ] Existing sessions are still present after restart.
- [ ] Renamed sessions keep their names after restart.
- [ ] Draft text is preserved when expected.
- [ ] No API keys or secrets are visible in normal chat or Work Log.

## Quick Failure Notes

If something fails, write down:

- Which step failed.
- Which agent tab was selected.
- The session name.
- The project path shown in the sidebar.
- Whether the issue happened in Conversation, Work Log, Terminal, or the sidebar.
- Any error text shown on screen.
