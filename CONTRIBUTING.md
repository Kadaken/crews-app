# Contributing to Crews

Crews is the desktop app in this repository. **Crews Lite** is the separate
small harness — three terminals and a relay — not this app.

One line each. Read it all; it is short.

- **Licence:** Apache-2.0. Open a pull request and you are licensing your change
  under it. No separate paperwork, no CLA.
- **Issues first for anything big.** Say what you did, what happened, your distro,
  and which agent CLI. Small fixes can go straight to a pull request.
- **Never paste raw Inspect output, diffs, logs or configuration into a public
  issue.** They can carry code, paths, remotes, prompts and secrets. Redact first.
- **Run the tests before you open the pull request.** The Python tests are in
  `tests/`. Say in the pull request what you ran and what passed.
- **One change per pull request.** A fix and a refactor in one branch is two
  reviews pretending to be one.
- **Say what you tested, not that it works.** "Built and ran it, the pane opened"
  is useful; "done" is not.
- **No new dependency without saying why** in the pull request, and what it
  replaces.
- **Layout:** Python server at the top level (`crews_server.py`, `commands.py`),
  Flutter desktop shell in `app/`, build and package scripts
  `install-native.sh` and `package-release.sh`.
- **Linux x86-64 is the supported target.** Patches for other platforms are
  welcome but must not break it.
