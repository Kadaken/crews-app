# Changelog

All notable changes to Crews are documented here.
Format follows [Keep a Changelog](https://keepachangelog.com/en/1.0.0/).

---

## [4.20.0] - 2026-11-27

### Security

- **Updates are signed.** Crews now checks an Ed25519 signature on the update
  file before it reads a single field. The signature is made with a key that
  never touches the web host, so someone who takes over the host cannot push an
  update. A missing or wrong signature means no update is offered, and the log
  says why. Both the main and the backup public key are built in.

---

## [4.18.2] - 2026-09-04

### Added

- **A wait says what it is waiting ON.** "I feel like we shouldn't need it to
  time out to find out. YOU would never do that, so why would it happen in
  crews?" Fair. A poll loop already runs its own check every twenty seconds;
  Crews now runs the same check and reports the answer — "still waiting -
  in_progress" — so an hour of waiting is not an hour of blank screen. Nothing
  is asked of the model and nothing new runs on the machine: it is the agent's
  own probe, at the agent's own cadence, and it speaks only when the answer
  changes. Read-only: a loop that would change anything is refused outright.

---

## [4.18.1] - 2026-09-04

### Added

- **A command that WAITS says how long it can wait.** A turn that never seemed
  to end turned out to be one shell command: `for i in $(seq 1 180); do ...
  sleep 20; done`, polling a CI run — up to an hour, with nothing visible until
  it returned. Not a loop of model calls, not fanned-out agents. The ceiling is
  read straight out of the command, iterations times the sleep, and drives the
  same progress bar as a timed command. Work is left alone: a loop with no
  sleep in it is not waiting.

---

## [4.18.0] - 2026-09-04

### Changed

- **You see the answer, not the working.** Everything an agent writes before
  its final `Complete:` — twenty-five progress notes, five earlier answers, any
  mixture — folds behind "said N things while working". Reachable in one click,
  never deleted, but out of the way. Reported after a turn that wrote
  twenty-five jargon-filled notes and then its reply: "it's TOO MUCH... I don't
  even know where to begin or where to stop." Asking the agent to write less
  had been tried three times in a day; this does not ask. A normal reply is
  untouched, because it begins with `Complete:` and has nothing before it.

---

## [4.17.3] - 2026-09-04

### Changed

- **Agents may not name internals in a reply.** "It calls
  org.kde.KWin.ScreenShot2, a Plasm... these are the kinds of things I don't
  need crews to tell me, it's jargon." No interface, class, function, file or
  identifier — say what it does instead: "the screenshot only works on KDE".
  "Plain words" had been in the shipped block for a day and could not be obeyed
  or checked; a prohibition can. A name he used first is still fair game.

---

## [4.17.2] - 2026-09-03

### Fixed

- **A reply that contains six answers now shows one.** The agent is told a
  progress note is one line and never uses the reply blocks. It did it anyway:
  one 5,257-character message arrived carrying SIX complete
  Complete/Found/Next/You answers and every one was drawn into the transcript
  — a wall three screenshots long. The last answer IS the answer; the earlier
  ones fold behind "said N things while working", reachable but out of the
  way. A normal reply is untouched, however many paragraphs, because the fold
  only happens when a second `Complete:` exists.

---

## [4.17.1] - 2026-09-03

### Fixed

- **The spinner cannot outlive the turn.** A timer read 1hr 17m while the
  bridge said nothing was running and the turn had finished cleanly. The
  stream's own ending clears everything for a turn that finishes in front of
  it; it cannot clear one whose stream died first -- a bridge restart mid-turn,
  a dropped connection -- and a dropped stream is deliberately treated as
  detached so that closing the window never kills a turn. The two-second poll
  already asks the bridge which turns are live, so it now clears a spinner the
  bridge says is over, and says why.

---

## [4.17.0] - 2026-09-03

### Added

- **Unmerge.** Merging six queued messages into one job can be undone: the
  queue goes back exactly as it was, with each message's own attachments,
  model and effort. Merge throws the originals away, so splitting the joined
  text would have returned the words and lost the rest -- the list itself is
  kept instead. The button says how many will come back, asks first if the
  merged message has been edited since, and forgets the offer once the queue
  is changed, rather than promising a restore that is no longer true.
- **Crews says when something on this machine dies.** It watched nothing
  before: its own five SIGSEGVs were found by hand days later, and a SIGABRT
  is still unexplained because nothing captured it while the evidence was
  there. systemd already keeps the list. A crash now shows in the chat in
  plain words -- "crews crashed reading memory it does not
  own at ... (pid ...)". It reports and does not act; what a crash means is
  yours to decide, and a turn spent on every audio-daemon restart would be
  worse than the silence it replaces.
- **Agents are told to declare what their work will produce**, and to wait for
  the machine before starting it. Both already existed and neither was asked
  for, which is why rows still read ENDED rather than VERIFIED.

---

## [4.16.1] - 2026-09-03

### Fixed

- **Crews says when it is running older code than what is installed.** The
  single biggest waster of the day. An install correctly queues its bridge
  restart while a turn is running -- so a build is never killed -- but nothing
  said so, and fixes that landed hours earlier looked like they had never
  worked. A line now appears while an update is installed and not yet running.
- **`/health` reports the version RUNNING**, not the one on disk. It answered
  4.15.2 while the process was 4.15.1, which is how the confusion started. The
  endpoint stays minimal otherwise: it is unauthenticated, so whether an update
  is waiting rides the authenticated poll instead.

---

## [4.16.0] - 2026-09-03

### Changed

- **More than one job is a button, not a list.** Five rows stacked over the
  viewer with no idea what any of them were: "instead of dropping a list, how
  about we turn it into a button... this keeps the clutter off the screen."
  One line now — how many, what they are, how long the oldest has run — and it
  opens to the full list when you want it. A single job is still a single
  line.
- **A row is named after the work, not the interpreter.** `bash
  scripts/package_flutter_release.sh` reads "package_flutter_release.sh", not
  "bash"; `python3 server/codeop_server.py` reads "codeop_server.py". "It
  shouldn't ONLY ever say windows. It should say whatever it's doing."
- **The same job started twice updates one row** instead of drawing another.
  A second row for work already on screen is clutter and a lie about how much
  is happening; the row says it was started again while the first was still
  going, which is the part worth knowing.

---

## [4.15.3] - 2026-09-03

### Fixed

- **A row has to earn its place.** Three more junk rows appeared -- `rm`,
  `disown`, `cd /tmp/...` -- all of them lines that merely CONTAINED a
  detaching word or ended in `&`, and all of them finished before the row was
  even drawn. A row is now opened only once something is really running under
  that name, or the command's own log has appeared: measured, after waiting
  three seconds for a just-forked shell to show up. A list of "trivial"
  commands would have been another hand-kept list, and this codebase has been
  bitten by one already.

---

## [4.15.2] - 2026-09-03

### Fixed

- **A row is only for work that outlives its turn.** A backgrounded Bash call
  does not: the client tracks that shell itself and brings the model back when
  it finishes. Opening a row for one put four "cd ~/... still
  running" lines on screen for a six-second `flutter test`, and not one of
  them could ever close, because a backgrounded shell has no process of its
  own to watch. Only a genuinely detached command opens a row now, and only
  when there is something to watch.

### Added

- **A turn that never started is ended.** Nothing arrives at all in ninety
  seconds -- not a token, not a tool call -- so it never began, and it blocks
  everything queued behind it. It says so and clears. A turn that is WORKING
  is never cut off, however quiet: that is the difference between dead and
  slow, and guessing wrong the other way would have killed a thirteen-minute
  build.

---

## [4.15.1] - 2026-09-03

### Fixed

- **The output is the work, not the process.** `build-windows` starts an ssh
  on the build machine and exits within seconds, so watching its name said
  "still running" for a wrapper gone nine minutes -- and would have declared
  "never seen running" about a build that was very much alive. A log that is
  still growing is a job that is still going, whatever is or is not in the
  process table. A row now ends only once the process is gone AND its output
  has stopped, and it only gives up when neither ever appeared.

---

## [4.15.0] - 2026-09-03

### Fixed

- **A running turn shows what it is saying NOW.** A finished turn already
  folded its narration behind "said N things while working"; a running one
  pasted every line into the transcript, because the collapse deliberately
  skips a message still in progress. On a seventeen-minute turn that was nine
  multi-line notes filling the screen. The newest stays visible and the rest
  fold behind the same control, live. Nothing is dropped.
- **The progress-note rule is countable too.** One line was already the rule;
  it is now one line, at most twelve words, what you FOUND rather than what
  you are about to try, and no file or function names -- he is not reading the
  code, he is waiting for it.

---

## [4.14.2] - 2026-09-03

### Fixed

- **A row says when Crews stops watching it.** When nothing of the expected
  name appears in the first sixty seconds -- a wrapper that hands off to
  something else, work that really runs elsewhere -- the watcher gives up,
  which is right: guessing it finished would be worse. But it went quiet about
  it, and the row kept reading "still running" while nothing was. It now says
  so, and points at the log.

---

## [4.14.1] - 2026-09-03

### Changed

- **Crews no longer ends a turn on your behalf.** Three watchdogs used to kill
  a turn: no output at startup, ten minutes of silence, thirty minutes of idle
  background work. A terminal does none of that -- it sits there and you
  decide. Asked for directly: "I want exactly how it works in terminal to be
  how it works in crews. no possible hanging or stopping." The thresholds stay
  as when to SPEAK: the turn keeps running and says, on repeat, that there has
  been no output for N seconds and that Stop will end it. Stop is now the only
  thing that ends a turn.

### Fixed

- **One tool call, one row.** A streaming assistant message arrives many times
  over, and the handler ran again for every tool call already in it -- five
  identical rows for one build, opened seconds apart. Each call is acted on
  once now, by its own id.
- **Run again refuses while the same work is already running.** Every click
  started another build: "it kept asking me if i wanted to restart the windows
  thing and i kept saying yes now i had all those extra ones pop up." Asking
  is not a guard when the answer is always yes.
- **A second start of the same work is called out** on the row, with how long
  the first has been going -- two at once is how three builds died today.

---

## [4.14.0] - 2026-09-03

### Added

- **A job can say what it will produce, and Crews checks.** "It just leaves me
  hanging, doesn't publish on its own." `crews-job start ... --produces
  dist/thing.zip` and when the work stops the row reads **VERIFIED** or **NOT
  VERIFIED** instead of just ended -- the file is there, it is not empty, and
  it was written after the work started. Free, deterministic, no model asked.
  Last run's artifact is not proof of this run, which is the exact lie that
  produced "published" about a build that had died.
- **Log and Run again, on the row.** Log shows the tail of the work's own
  output. Run again runs that job's OWN command a second time -- never
  anything new, refused while it is still running, and it asks before it does.
- Only a checked answer gets a colour. A job that declared nothing still reads
  ENDED in grey: a detached process leaves no exit code, so "complete" would
  be inventing the answer.

---

## [4.13.1] - 2026-09-03

### Added

- **`crews-job wait` — hold until a condition is true, for free.** Three
  Windows builds died in one afternoon, each launched while the last VM was
  still shutting down. `virsh domstate win11-build` said `shut off` the whole
  time and nothing looked. A shell command now runs every few seconds until it
  succeeds, with the wait shown on its own row; exit 0 means go, exit 1 means
  it never came true and the work must not start. No model, no tokens, no
  turn spent waiting.

### Fixed

- **A finished background job no longer says STOPPED in red.** Asked, of a
  build that had in fact SUCCEEDED: "so this here 'stopped' in red, what does
  that tell me?" A detached process leaves no exit code behind, so Crews cannot
  know how it went — the row now reads ENDED in grey and lets the last line
  the work wrote be the evidence.

---

## [4.13.0] - 2026-09-03

The release that stops lying about what it knows.

### Added

- **Work that outlives its turn is declared and shown.** A reply said "about 9
  more minutes, then I publish", the turn ended, and the window showed nothing.
  The build was on another machine, so Crews could never have detected it.
  Agents now have `crews-job start` / `crews-job done`, wired to their own chat
  through the environment Crews launches them with, and a row sits above the
  message box with the title, the agent's own note and how long it has been
  running. It stays there between turns. No bar and no estimate -- elapsed time
  is measured, progress is not.
- **An outdated client is found and named.** Twenty seconds after opening, a
  dot on Options and a tooltip saying which; one button updates every client
  that is behind. Clients moved in beside the agents.

### Added

- **An Crews session now gets the MCP servers a terminal gets.** Measured: a
  plain `claude -p` saw NINE servers; the same CLI launched by Crews saw ONE.
  The cause was `--strict-mcp-config`, which exists so the curated list is the
  only list -- and which also discards every claude.ai account connector,
  because those are fetched from the account and appear in no file on this
  machine. Declaring them by URL does not work either; they come back needing
  authentication with no tools. Strict is gone, and what must NOT load is said
  by name in Claude's own per-project settings instead: the codex server that
  hangs the startup handshake, anything switched off in the Tools panel, and a
  heavy toolkit outside its own kind of project. Verified after the change:
  seven servers in an ordinary project, and a Godot project keeps its toolkit.
- **A real progress bar on background work -- on its third run.** Asked for:
  "when I download something from the internet I get a load bar... why can't
  we just make something that seems like we can see when it's going to
  finish?" A download has one because the server sends the total size up
  front; a build sends nothing. So the total is the job's OWN past runs, timed
  the same way commands already are, and nothing is drawn until there are
  three of them and the job is reliably slower than a minute. Past its usual
  time the bar stops filling and says "longer than usual" rather than
  pretending to know.

### Fixed

- **A job whose log goes silent says so.** Watching the process was not
  enough: a local wrapper can be alive while the machine it talks to is off,
  which is how three builds in a row died with their log frozen on
  `== building ==` while the chat promised twelve more minutes. The row now
  reports when the job's own output stops -- after three minutes, then at most
  once a minute -- with the last line it wrote. It reports SILENCE, which is a
  fact; it does not say the work has died.
- **The row moved off the message box** and up beside the viewer, where the
  rest of the work is shown. Reported: "it's kind of intrusive where it's at."
- **A bridge restart used to strand a row for ever.** The watcher is a thread
  in the bridge process, so restarting it left "still running" on screen with
  nothing looking at it. Watches are picked back up on start, a job whose
  program is already gone is ended and says so, and a resumed job keeps its
  real duration from its own start time rather than restarting the clock.
- **Background work that STOPS now says so.** Clearing the row silently was
  the same failure in a new place: a build killed twenty seconds in looked
  exactly like one that ran to completion. The real case -- the build VM was
  shut off, the log stopped on `== building ==`, and for twenty minutes
  nothing said so while the agent claimed thirteen more minutes and then
  published. A job now ENDS rather than disappearing, and the row stays until
  it is dismissed, carrying how long it actually ran and the last line its own
  log wrote. Both measured. Nothing claims it succeeded, because nothing can
  know that.
- **Crews now sees detached work itself, without being told.** 4.12.0 gave the
  agent `crews-job`; that still depended on the agent remembering. A real turn
  ran `setsid nohup ~/bin/build-windows > ... &`, said "about 13
  minutes, then published", and went Done with nothing on screen. That command
  came through the Bash tool and the bridge read it and threw the fact away.
  A detached command (`nohup`, `setsid`, `disown`, a trailing `&`) or a
  `run_in_background` Bash call now opens the row by itself, named after the
  program rather than the wrapper. The row clears when nothing of that name is
  running any more -- measured, not an estimate running out. A program that
  never appears under that name is left alone rather than guessed finished.
- **Replies in Crews were still walls of text** while the same model in a
  terminal answered in three lines. Two causes. The shipped block and
  `Crews.md` both defined the same five reply blocks in different wordings, so
  the agent had one rule twice and obeyed neither -- against the owner's own
  standard, never state the same rule twice. And every limit in it was an
  adjective: "plain words", "a wall of text is a failure". Those shortened
  nothing. The rules are now countable -- one line means one line, no bulleted
  list under a block, six lines and 120 words for the whole reply, nothing
  before `Complete:` or after `You:`, and a mid-turn note never uses the
  blocks at all. When the owner's own rules already give the shape, only the
  counts are sent.
- **`Found:` was being used to explain, not to report a failure** -- how the
  agent read a request, or the reasoning behind the question it was about to
  ask. Reported: "why doesn't it just skip that line and go straight to the
  question it has for me?" It is now for a failure only.
- **A project chat opened in Conversations after a restart.** Two faults
  behind it. The Options dialog sent a hand-built list of the six settings it
  shows, and the bridge stores that map whole -- so pressing Save there
  DELETED every display preference the dialog does not show, including which
  sidebar tab you were on. With that gone the fallback is Conversations, and
  the restored project chat came with it. Options now saves on top of what is
  there. And the chat itself decides: a project chat opens in its project
  whatever a preference says.
- **The session cost was 4.8x too high.** The Claude CLI reports
  `total_cost_usd` for its whole resident process, not the turn that asked for
  it -- measured across three prompts down one process: $0.0308, $0.0341,
  $0.0372 for real spend of 3.1c, 0.3c and 0.3c. Crews read each as that turn's
  own bill and added them up. One 219-turn chat showed $2,886 against $599
  actually spent. A turn now reports what it spent, the per-turn spend ceiling
  reads the real figure, and stored turns are rewritten once, keeping what the
  client reported.
- **The live "Tools" count counted things that were not tools** -- reasoning
  rows, reports, notes -- so the strip read 99 while the breakdown beside it
  listed 54, both claiming the same turn. It now counts what the saved
  transcript counts.
- **The Tools dialog's "Whole session" line was the running turn's figure.**
  Tool tokens were never written to disk, so the session total started at zero.
  Recorded per turn and summed now.
- **Every .dart, .go, .java, .swift, .sql and extensionless file opened as
  "Loading" forever.** Whether a file held text was decided by a hand-kept list
  of 25 extensions; anything else came back empty with no error and the pane
  had nothing to draw. A file is now judged by its bytes. Pictures, video and
  known binaries are still refused without being opened.
- **A pane that got an answer no longer says "Loading".** An empty answer says
  which it was: an empty file, or not a text file.
- **Options that were themselves questions**, side by side and truncated.
  Real choices are stacked, lettered and full width.
- **Codex read "Unavailable - missing executable"** while running fine -- a
  one-second failure during its own update was cached as permanent.
- **A pane for a file that does not exist** is removed rather than reading
  "file not found" forever.
- **Leaving project mode could strand a project chat** in Conversations with
  its project pane gone. It refuses and says why.

---

## [4.11.0] - 2026-09-03

The release that stops guessing and stops overspending.

### Added

- **Agents can ask a question without ending their turn.** This is the single
  biggest reason answers here were worse than the same model in a terminal: in
  headless mode a question ends the turn, so an unsure agent guessed and
  carried on rather than checking. The route to answer a live turn already
  existed; nothing had told the agent it could use it. Buttons appear beside
  the question, the answer arrives mid-work, and the turn never stops.
- **A ceiling on helper agents.** Measured on one real turn: a request to move
  a badge became 125 tool calls and 15 helpers over thirty minutes, with
  orchestration set to direct. Each helper rebuilds the whole context before it
  starts. `turn_helper_limit` stops a turn that has started too many, and the
  shipped standard now says to do the work yourself.
- **Agents receive the owner's own rules**, from `~/agent-docs/Crews.md`, rather
  than a summary of them written into the app.
- **A real countdown on a long command**, timed from that command's own past
  runs, and a live report of files changing on disk or the machine working --
  so a build inside a virtual machine no longer looks dead.
- **A queue that can be held**, so a message written before a reply is not the
  answer to it.

### Fixed

- **The loading bar appeared on every turn.** It compared this turn to other
  turns, which measures other work. Deleted; a bar now appears only when a
  command, the disk, or a real deadline is behind it.
- **A viewer pane could sit on "Loading" forever** when its file could not be
  read. Four of them at once for seventeen minutes is indistinguishable from a
  frozen app.
- **A finished turn could keep a running bar**, and a reply landing out of view
  said nothing. The pill now reads "new reply".
- **Answer buttons stayed live on every old message**, so clicking one sent a
  question from half an hour earlier. Only the newest reply carries them, and
  the same answer cannot be queued twice.
- **A queue fired on reopening the app**, sending a message written hours
  earlier with no warning.
- **Installing crashed the running app.** The installer overwrote a
  memory-mapped library in place; it now replaces by rename, and it queues its
  own bridge restart instead of asking for a second run.
- **A stopped turn now says who stopped it** -- four unrelated things printed
  the same sentence.
- **Your account's own limit** no longer looks like the agent's answer.

---

## [4.10.1] - 2026-09-01

### Added

- **A real countdown on a long command.** Every shell command is now timed from
  the moment it starts to the moment it returns, and remembered by shape, so a
  command that has run before can say what it costs -- "4:00 left" on a build
  that has taken about five minutes the last few times. Measured, not
  estimated: the bar added in 4.10.0 compares a running turn to other turns in
  the same conversation, which answers "is this unusual" and nothing about
  builds, and an ETA written into a reply is the agent's own prose.

  It appears only for commands that have run at least three times and reliably
  take over a minute, so it is never shown for something that would be gone
  before it was read. It clears the moment the command returns, rather than
  sitting full for the rest of the turn.

---

## [4.10.0] - 2026-08-28

### Added

- **Agents are now told how to answer, not only how to work.** The shipped
  standard governed the work and said nothing about the writing, so a reply
  that followed it perfectly could still bury the answer in four paragraphs of
  narration. Every reply now has a fixed shape: what changed, what failed in
  three lines at most, what happens next, and one question at the end. Nothing
  asks for less information -- it asks for the same information in an order
  where the first line is always the answer.
- **Both instruction blocks are visible and switchable**, in Options under
  "What every agent is told". They were being added to every prompt with no
  way to see or change either of them, so a reply that ignored the shape
  looked like the agent's own habit rather than a setting. Two switches, not
  one: someone who wants ordinary prose should not have to give up the work
  rules to get it.
- **A progress bar on a running turn.** It fills toward how long a turn
  usually takes in that conversation, and says "about as long as usual",
  "longer than usual" or "much longer than usual". Deliberately not a
  percentage of completion: measured across 933 finished turns here, the 25th
  percentile is 18 seconds and the 90th is 410 -- a 23-fold spread -- so any
  claim of "60% done" would be invented. It is not drawn at all until there
  are eight finished turns to compare against.

### Fixed

- **The app dropped the turn duration the bridge had always sent.** That
  figure is what makes "is this one normal?" answerable.

---

## [4.9.4] - 2026-08-27

One fault, found by auditing 4.9.3 against the app's own privacy document a
few hours after publishing it.

### Fixed

- **Every installed copy was asking kadaken.com how many downloads there had
  been, every fifteen minutes.** Being told when somebody downloads your
  published app was written for the person who publishes it, and then started
  in every copy. A stranger's machine polled a site they have no interest in,
  and would have been shown a desktop notification saying "Someone downloaded
  your app" about somebody else's business. Nothing about them was ever sent,
  but an app whose privacy document opens by saying it has no telemetry or
  analytics should not be making unrequested outbound calls at all. It is now
  off unless switched on, and it ships inert.

---

## [4.9.3] - 2026-08-27

The release that can be replied to. 4.9.2 shipped before the audit that found
these, so the published download still had no way to reach anyone.

### Fixed

- **The app had no contact address anywhere in it.** Options now has a "Found
  something?" card: one mail button, one link to the site, and the version
  beside them. The website said "Report a problem" in three places; somebody
  who installs the app and hits trouble two days later has closed that tab.
- **Reporting a security problem was a closed loop.** The shipped security
  document said to use "the contact listed on the release page". That page
  returns 404 to everyone, so a real security finding had nowhere to go.
- **The .deb's only contact was a GitHub noreply address**, which bounces by
  design, and it carried an old username and a numeric account id -- the one
  identifying thing in the whole package, and unusable. It is now a real
  address, with a homepage.
- **The third update address could never work.** It pointed at a private
  repository and returned 404. A fallback that cannot work is worse than one
  fewer, because it looks like cover and is not.
- **The shipped README told people to clone a repository they cannot see.** It
  now says the source is not public yet, and where to write instead.
- **A stopped turn now says who stopped it.** Four unrelated things printed the
  same sentence: pressing Stop, closing the chat, a spend or time ceiling, and
  killing a stale connection to recover from one.
- **Your account's own limit no longer looks like the agent's answer.** The
  client writes it where the reply goes; it is now marked as what it is, with
  the time it resets, so the same message is not sent again into the same wall.

### Added

- **You are told when somebody downloads.** Every fifteen minutes, and it says
  whether it was somebody new: "1 new download: 1 x appimage. Someone new,
  never seen before. 376 all time."

---

## [4.9.2] - 2026-08-26

Nothing the agent says disappears, and a question it asks can be answered with
one click.

### Fixed

- **Messages vanished mid-turn.** Anything the agent said before running
  another command was deleted from the chat. Two halves had the same wrong
  rule -- only the last message of a turn counted -- one in the saved
  transcript and one in the live pane, which told itself to wipe whenever a new
  message began. An agent that asked a question and then kept working always
  erased its own question.
- **Creating a project offered to build it inside the project you were in.**
  The folder box was prefilled with the open project's path. Creating now
  starts empty, and an empty box means the projects folder you chose.
- **New projects went to a hidden application folder** rather than your
  projects folder, where you would never find them and where they would be
  lost with the app's data.
- **Setup discarded your answer** about which folder holds your projects if
  that folder already existed, so nothing was ever written down.
- **Installing killed whatever turn was running**, in silence. The installer
  now refuses the restart and says so.
- **The queue window had a stop-only button beside the send button**, which
  made the send button look like it would not interrupt. And a send that could
  not go through said nothing at all.
- **The divider between the chat and the viewer answered one pixel of mouse.**
  It looked eleven wide. The grab area is fourteen now, and the drag follows
  the pointer instead of adding up frame deltas that drift.

### Added

- **Clickable answers on a question the agent asks.** They stay after the turn
  ends, they carry the question with them so a bare "yes" cannot arrive
  meaning nothing, and while the turn is running they go straight into it
  rather than onto the queue. A question offering a real choice gets its own
  branches as buttons; anything else gets Yes / No / Not now and a box.
  Measured across 121 real questions: buttons on 106 of them, up from 45.
- **Open or create** is now asked before the project dialog, instead of one
  dialog quietly doing both.

---

## [4.9.0] - 2026-08-13

The release that stops Crews making answers worse than the same model in a
terminal.

### Answer quality
- **Automatic routing to cheaper models is OFF, and off by default for everyone.**
  Crews was injecting a policy telling the agent to hand research to Haiku and
  routine work to Sonnet, with worker profiles pinned to those models at LOW
  effort, and nothing on screen said it had happened. Community measurements put
  subagent-heavy runs at around 7x the tokens of a single thread.
- **Every reply now says which model wrote it.** The value was already recorded
  and used for pricing; it was never printed.
- **The forced "Understood:" opener is gone.** It demanded a restatement on every
  reply, so with nothing accurate to restate the model invented one.
- **Rules Claude already reads are no longer injected.** Claude Code reads your
  CLAUDE.md itself. Injected per turn for Claude: 6,969 characters down to ~1,600.

### Correctness
- **Codex token figures were the thread's running total, not the turn's.** Three
  of six fields were never reduced because the field names did not match. 302
  historical turns repaired: 57 rebuilt from Codex's own records, 245 marked
  unknown where the source was deleted.
- **Token totals include cache.** They were input plus output only, the two
  smallest numbers.

### Interface
- **Click anywhere in the message box** to start typing.
- **New icon**, built to stay legible at taskbar size.
- **A button that writes CLAUDE.md, AGENTS.md and GEMINI.md** into a project, so
  each client reads its own rules instead of Crews injecting them.

---

## [4.8.0] - 2026-08-08

A night of reading-comfort and honesty fixes, all reported from use.

### The app stopped hiding its work
- **Answers now type out as they are written.** The client had been streaming
  the reply all along; the bridge kept the token count off those events and
  threw the text away, then printed the finished answer in one lump. Measured
  before: 224 characters delivered as a single event at 3.09s of a 3.10s turn.
  After: first text on screen at 1.53s, updating nine times as it went.
- **Idle processor use dropped from 47.7% of a core to under 3%.** Every scroll
  pane started a ticker and never stopped it, so each open pane held the whole
  app at render speed with nothing happening.
- **A document window's border surges** when that document changes. Green while
  an agent is typing into it, blue for any other change.
- **The viewer scrolls to what changed.** It follows the tail while a write
  streams, and jumps to the first differing line after an edit lands.

### Reading
- **Seven reading fonts, all bundled**: JetBrains Mono, Lexend, Atkinson
  Hyperlegible, Comic Neue, Source Code Pro, VT323 and Cascadia Mono. Each is
  drawn in its own face in the picker, and applies the moment it is chosen.
  Sizes are nudged per face so switching changes the look, not the size.
- **Ctrl+wheel zooms the file viewer**, with its own saved size.
- **A whole reply can be dragged across.** Every block was its own selectable
  island, so a drag died at the end of the first paragraph.
- **No long dashes anywhere.** 37 in the app's own text, 71 in the bridge's.
- **"Concise" no longer means jargon.** It had one rule, be short, and nothing
  about plain words, so it produced raw identifiers dropped into sentences.

### Handoff
- **A handoff no longer fails on a name already in use.** It steps past taken
  names instead of refusing.
- **A handoff from a project lands in the project view** rather than opening as
  a loose conversation.
- **A handed-off chat says so** instead of opening blank.
- **Automatic handoff can no longer loop.** It claimed its marker only after a
  fully successful run, so a failure licensed an immediate retry. Ten empty
  sessions were created inside one minute on 2026-08-04 that way.

### Storage
- **Pasted screenshots are no longer stored as message text.** A multimodal
  message arrived as a list and was stringified whole, so megabytes of encoded
  image became the message body, in a file rewritten on every save. One chat
  had reached 26.9 MB across 25 turns. Existing chats were migrated: 167 images
  written out to files, store down from 203 MB to 119 MB, no turn lost.

### First run
- **Crews offers a home for your projects.** It has always built its own folders
  unasked but never suggested one for your work, so a fresh install opened with
  an empty Projects list and nowhere obvious to put anything. Offered, never
  assumed.

---

## [4.7.3] - 2026-08-07

### Changed
- **The licence no longer argues against ever charging.** It said it governed
  "this release and every release after it". It now says what was meant: each
  release keeps the licence it shipped with, later versions may be offered on
  paid or subscription terms, and nobody loses the licence on a build they
  already hold.
- The README no longer points at a sponsorship page that was never set up.

## [4.7.2] - 2026-08-07

### Changed
- **The packages now carry the closed licence.** 4.7.1 was built before the
  relicensing landed, so the file inside it still said AGPL-3.0 — meaning the
  build people could download granted the right to fork and redistribute it.
  This one does not.
- **Kadaken is the maintainer**, not LOZ Labs. That name shipped inside the
  .deb to everyone who installed it.
- **Downloads come from kadaken.com.** Publishing copies the packages onto the
  site under stable filenames, so a download link never breaks on a release
  and never depends on the source repository being public.

## [4.7.1] - 2026-08-06

### Changed
- **Relicensed.** Crews is no longer open source. It stays
  free to install and run, but it may not be redistributed or modified.
  Changes are made by Kadaken and go out to everyone — if you need something
  different, write in and ask. MIT let anyone rebrand it into a closed
  product; AGPL, briefly used, stopped the rebranding but still let anyone
  fork it. Neither was what was wanted. Releases already published under MIT
  or AGPL keep those terms for whoever has them; this applies going forward.
  The 4.7.0 packages were built before any of this and still contain the MIT
  text.

### Fixed
- **A turn that finished without writing a reply showed a green "Done"** over
  an empty bubble. It now says so, and points at the steps.
- **A message meant for another project could be sent into the wrong chat.**
  Asking about one project by name inside another's chat now warns first — a
  word distinctive enough to belong to a single project is enough on its own.
- **A queue could be lost on restart.** It lived only in the workspace tab
  list, which is replaced wholesale on every save; it now belongs to the
  session and survives.
- **A usage field that changed shape killed every turn in a chat.** All
  client-reported numbers are now parsed defensively.
- **A busy agent could lock you out of your own app** — work events and
  streamed deltas are coalesced instead of rebuilding the UI per event.
- **Stalls are reported every minute** with a running total, instead of once.
- **Read-only git calls are cached**, so a slow repository no longer stalls
  requests and reads as "Crews is stuck".

---

## [4.7.0] - 2026-08-05

### Added
- First-run “Welcome to Crews” setup with truthful, read-only client
  detection, rescan, privacy guidance, and custom-client direction.
- Linux x86-64 beta packages built from tracked source in a neutral private
  directory, with working bridge launchers, runtime tools, license notices, and
  `SHA256SUMS`.
- Public privacy, security-model, and beta-release checklists.

### Security
- Gemini no longer receives bypass/yolo flags in safe mode.
- Local-model shell, app-launch, delegation, and connector tools are unavailable
  in safe mode; Codex no longer updates its global installation automatically.
- The bridge token is created before the first UI request, saved keys stay in
  private app data, conversation deletion also removes Crews-owned artifacts,
  and in-place beta updates are disabled pending signed manifests.
- Manual viewer saves detect concurrent changes before overwriting, attachment
  and clipboard imports are quota-bound, outbound local-tool URLs reject private
  network targets, and project deletion refuses active sessions or dirty Git
  worktrees.
- Automatic project memory is off on fresh installs.

### Fixed
- Composer drafts and the last open project/conversation now survive a clean or
  unexpected app restart; failed queued prompts are restored instead of lost.
- Packaged launchers now target the actual Linux executable and start the local
  bridge consistently in AppImage, tar, and deb installs.
- Packaged batch/Qwen runtime tools now live where the bridge resolves them.

## [4.6.5] - 2026-08-05

### Added
- **The register-project dialog scans for you** (reported: "the create or
  register new project button isn't useful... couldn't it auto scan for
  what it thinks could be new projects and list them in clickable
  buttons?"). Opening it now checks the usual project folders for anything
  that looks like a project — a Godot game, a Flutter app, a git repo, a
  Python or Node project — that isn't registered yet, and lists each as a
  one-click button (name · what it is, full path on hover). Click = added.
  Backup/snapshot copies are skipped. Typing a name and path still works
  exactly as before.

### Fixed
- **The 4.6.4 close prompt never actually fired.** Flutter's engine
  intercepts the window close itself, so the prompt is now attached to the
  engine's own exit-permission hook — and it asks the bridge for ALL
  running turns, not just this window's own, so detached background work
  gets the ask too. Verified live: closing mid-turn shows the dialog;
  "Yes — keep working" closes the window while the turn keeps running.

---

## [4.6.4] - 2026-08-05

### Added
- **Closing the window now asks before leaving mid-turn work** (reported:
  "i started a process, and closed it. and it didn't prompt to keep claude
  running"). If any chat is still working, the close button opens a prompt:
  *Yes — keep working* closes the window and the turn keeps running in the
  bridge, with the reply saved for next open; *No — stop the work* stops the
  running turns first. Built into the app's own window code this time — the
  `window_manager` plugin attempt (4.6.3, withdrawn) threw at startup and
  the app never opened. If the app is ever hung, a second click on close
  within/after three seconds closes the window unconditionally.

### Fixed
- **A turn that finished in the background came back as "Cancelled — no
  reply was written"** even though the bridge had finished it and saved the
  reply. On load, the app stamped every persisted "running" turn as
  interrupted. It now asks the bridge (new `/turn/active`) whether that turn
  is genuinely still running: if yes, the bubble stays "Working…" and the
  transcript reloads itself when the turn ends; only truly dead turns get
  the Cancelled label.
- **The app wouldn't open at all** — the 4.6.3 install had left the previous
  (broken) binary in place because the running app blocked the copy. The
  install now replaces files by unlink-first, and the installed build was
  verified by checksum against the built one.

---

## [4.6.3] - 2026-08-04

### Fixed
- **A turn that was cut off showed a green "Done"** (reported: "this is a
  problem fable just says Done"). When the stream ended and the backend never
  said the turn had finished — exactly what happens if the bridge dies
  mid-turn, since every client is a child of it — the app assumed success. A
  turn that had written 15,507 tokens and no reply was labelled complete. No
  `done` event now means `interrupted`.
- **A cut-off turn showed an empty bubble.** It now says it was stopped before
  it finished and that its work is in the steps, instead of looking like the
  agent said nothing.

### Not shipped
- The "ask before closing while agents work" prompt was built and then
  REMOVED. It needs `window_manager`, whose native side did not register —
  the app threw `MissingPluginException` at startup and drew no window at
  all. The build compiled cleanly, which is exactly why compiling is not
  proof. It will come back once the plugin registration is sorted, and next
  time the app gets launched before it ships.

---

## [4.6.2] - 2026-08-04

### Added
- **A step says what it actually ran.** "Ran a command" after ninety seconds
  told you nothing about what was taking so long. Claude sends the command;
  Crews was throwing it away. A step now reads `magick icon.png -resize 44x44`,
  shell wrapper stripped, cut at 110 characters. Saved with the turn, so a
  finished chat still shows it.
- **You can name a project chat when you start it** (requested: "I should get
  to CHOOSE the title of the chat"). The New project chat box has a name field
  at the top. Left blank, the next free number is used.

### Fixed
- **Every project chat was called "<project> 1".** The number was hardcoded, so
  a tab strip of seven CodeOp chats was seven identical labels. New chats take
  the next free number, and the 25 already-duplicated titles were renumbered by
  age — each keeping its own name, with the old titles saved.

---

## [4.6.1] - 2026-08-04

### Added
- **A red stop square beside the send arrow while a turn runs** (requested:
  "make the interrupt option present upon typing next to the arrow to the
  left... pressing the regular arrow sends next message to queue"). The single
  button used to BECOME Stop while working, so there was no way to queue the
  next message without first interrupting the work. They are two buttons now:
  red square stops, arrow queues. The square only exists while something is
  actually running — a stop button with nothing to stop is a dead control.

---

## [4.6.0] - 2026-08-04

### Fixed
- **The context bar was reading five times too full** (reported: "how the fuck
  can crews already be at 88 context limit when we'd be nowhere near that
  here"). The list of models with a 1-million-token window was written when
  4.6/4.7/4.8 were the newest and never grew — so `claude-opus-5` and
  `claude-sonnet-5`, the models actually in use, fell through to the
  200,000 default. Every session on them showed as good as full. It now
  matches the model FAMILY rather than each dated build, so the next release
  is not missed the same way. Haiku stays at 200,000, which is genuinely its
  size.

---

## [4.5.9] - 2026-08-04

### Fixed
- **A new project chat thought the project had been wiped** (reported: "even
  though I started a brand new codeop project chat... it's acting like it
  doesn't know them and telling me agent state was wiped"). Each chat is its
  own client session, so a fresh one starts with no history — and an agent
  that opens a project, reads its state file and recognises none of it can
  reasonably conclude the state was lost. It is now told how many other chats
  the project has, that their history is not visible from here, and that
  unfamiliar notes are expected rather than evidence of loss — with an
  explicit instruction never to announce state was lost or re-do work on that
  assumption.

---

## [4.5.8] - 2026-08-04

### Fixed
- **A chat whose folder had been deleted was dead** (reported: "crews
  conversation yielded no response"). It answered with a bare
  `[Errno 2] No such file or directory` and stopped. Thirty-seven stored
  sessions pointed at folders that no longer existed — scratch folders cleaned
  up, projects moved or renamed. The folder is now repaired before the client
  launches: it falls back to the project folder, or your home folder, and says
  in plain words which folder went missing and where it is running instead.

---

## [4.5.7] - 2026-08-03

### Changed
- **Tool names from MCP servers read in plain words too.** A step said
  `mcp__crews-batch__strip_halo` — the wiring showing through. Crews's own batch
  tools now get a sentence ("Cleaned the shadow off images", "Ran the
  project's tests") and a tool from any other server at least loses the prefix
  and the underscores.

---

## [4.5.6] - 2026-08-03

### Added
- **A Run Tests button in the project header.** The work already existed as a
  tool an agent could call, but you should not have to ask an agent to run
  your own tests. It sits beside Refresh, spins while it runs, and puts the
  verdict in the status line — "test passed — Ran 213 tests in 12.208s" —
  rather than a wall of log. It runs exactly what an agent's `run_task` runs,
  by importing the same tool rather than keeping a second copy that could
  drift.

---

## [4.5.5] - 2026-08-03

### Added
- **Three more batch tools**, taking the set to nine (requested: "make
  anything a coder would want automated automatable and easy... if that means
  changing 20 picture files at once. or several documents").
  - `batch_replace` — change the same text across many documents in one call.
    Dry run first, listing every file and how many times the text appears.
  - `run_task` — run the project's own tests, build or checks and return a
    SHORT result: passed or not, the last few lines, and the failures. It
    recognises Flutter, Rust, Node, Python and Godot projects, and finds tools
    installed outside the system path. A full test log is thousands of tokens
    of output to learn one thing; this returns three lines.
  - `project_health` — file counts by type, the biggest files, and how many
    TODO/FIXME markers are left.

---

## [4.5.4] - 2026-08-03

### Added
- **Batch tools for every client** (requested: "crews must be able to do batch
  work. Give Crews a ton of tools that our clients can easily take advantage
  of"). Six tools that sweep a whole folder in ONE call instead of a shell
  command per file: `find_files`, `image_info`, `batch_resize`, `strip_halo`,
  `find_in_files`, `batch_rename`. A measured turn spent 30 shell commands
  doing what one of these does, and paid for every command's output landing
  back in its context.
  - Anything that changes files is a **dry run by default** and reports what it
    would do. You have to ask twice.
  - Anything that changes files **backs up first** and says where.
  - Every path is confined to the project folder, and one call cannot touch
    more than 500 files.

---

## [4.5.3] - 2026-08-03

### Added
- **The agent is told what you are looking at** (requested: "I want it to be
  self aware. if I have a specific tab open in project manager. I want it to
  know which tab is open so if I say 'see the folder icon in the viewer? it
  needs to be altered'"). Each message now carries one short note naming the
  open project, the file in the viewer and which file list you are on. Nothing
  is sent when no project view is open, because it rides on every message and
  has to earn its place.

---

## [4.5.2] - 2026-08-03

### Added
- **Every client says what it thinks you asked before it works** (requested:
  "I would like claude and codex and every other agent to tell me it
  understand what i want before it gets to work. that way working has more
  meaning"). Each reply opens with one `Understood: …` line. The first
  wording asked politely and was ignored the moment there was real work to do
  — measured — because the rule telling Claude not to narrate process
  outranked it. It is a required format now, carved out of that rule, and for
  Claude it rides in the system prompt itself.

### Fixed
- **Turns could spin "Working" forever.** Every client runs as a child of the
  bridge, so a restart kills them — and the cleanup that resolves those only
  ever looked at the NEWEST turn in a session. Any turn you had sent past
  stayed running: eight of them here, the oldest from June. All unfinished
  turns are swept now.

### Changed
- **Terminal green.** The text still read minty because of how much blue was
  in it — 157 originally, 133 after the first pass, 68 now (requested: "can we
  make the text of crews from the client more terminal green?").

---

## [4.5.1] - 2026-08-03

### Fixed
- **A new turn opened already showing the last turn's steps.** The running
  card read the whole session's work log, so four seconds into a fresh turn it
  listed four steps it had not taken yet — the previous turn's, word for word.
  The card now reads only the turn running right now, which is cleared the
  moment a turn starts. A finished reply's "N steps" toggle still reads the
  full log, which is what it should.

---

## [4.5.0] - 2026-08-03

### Fixed
- **Crews's own launch command showed as a step** (reported: "this is
  unacceptable"). The first thing every turn listed was
  `$ claude -p --output-format stream-json --input-format stream-json …` —
  Crews starting the client, not work the agent did. The bridge already tells
  the two apart, so only the agent's own commands are shown now. It was also
  being counted as a tool call, so every turn claimed one more than it ran.

### Changed
- **Steps read in plain words** (reported: "I'm glad it's doing it but no one
  knows what this means"). "Bash" is now "Ran a command", "Bash
  icon_head.png" is "Ran a command on icon_head.png", Grep is "Searched the
  files", Task is "Handed work to a helper". A tool nobody has taught Crews
  about keeps its own name rather than getting a wrong guess.

---

## [4.4.9] - 2026-08-03

### Changed
- **The client marks lost their boxes** (requested: "id still like them to be
  removed from their boxes"). Each of the four sat in its own bordered tile —
  four extra frames in a row you look past to reach the logo. The marks are
  bare now, and drawn at their full size: the boxed variant renders the logo
  at about 84% inside its tile, so dropping the frame made the logos bigger
  too. Which client you are in is shown by that mark being bright with its
  label lit, instead of by a box around it.

---

## [4.4.8] - 2026-08-03

### Added
- **The client row is back under the message box** (reported: "the clients are
  not in the project chat under the text bar"). It came out in 4.4.6 because
  the three bars were at three different widths and it was the odd one. That
  was the real complaint, and it is fixed: the row is inset 18px like the
  message box above and the usage strip below, so all four line up. Its logos
  are 30px now, matching the chat tabs.
- **Crews opens maximised on the right screen.** A KWin rule places
  it and maximises it on open. Deliberately maximised rather than true
  fullscreen — fullscreen hides the panel and makes switching windows awkward.
  Apply-on-open, so moving or un-maximising it afterwards still works.

---

## [4.4.7] - 2026-08-03

### Changed
- **Bigger client logos on the chat tabs** (requested: "the client images need
  to be bigger... the ones on the chat tabs in the project chat section"). The
  logo is how you tell one project chat from another at a glance, and at 22px
  it was the smallest thing on a 192px tab. Now 30px, which the 42px tab strip
  takes with room to spare — checked for overflow, none. The tab being dragged
  matches, so it does not shrink mid-drag.

---

## [4.4.6] - 2026-08-03

### Removed
- **The client row under the message box is gone** (requested: "for once let's
  remove the client boxes all together, the conversation panel doesn't have
  them. They just take up space"). Added in 4.4.3, removed one version later —
  it cost height in the one place height is worth most.

### Changed
- **The bars under the chat are all one width now.** The context bar, the
  message box and the usage strip were inset 24, 24 and 18 pixels — three bars
  stacked on each other at three different widths (reported: "The chat box,
  info bar and client boxes are all different sizes"). All three are 18 now,
  which is the widest of the three, so the message box got longer as well as
  straighter.

---

## [4.4.5] - 2026-08-03

### Fixed
- **The whole project pane flinched when you changed chat** (reported: "the
  entire project skips when i click a new client... it should never make the
  project box skip"). Every chat switch reloaded the project's files, and a
  reload empties the tree before refilling it — so the file list, the viewer
  and the tree all blinked even though the project had not changed. The files
  are now only rebuilt when you actually move to a different project.

---

## [4.4.4] - 2026-08-03

### Changed
- **Tapping a client now opens that client's chat** (requested: "if you
  switched clients it would just swap the chat to the next clients chat box").
  4.4.3 started a fresh chat every tap, which piled up empty conversations and
  lost the one you were in. It now lands on the project's newest chat with
  that client, and only creates one when the project has none.

---

## [4.4.3] - 2026-08-03

### Added
- **Your four favourite clients now sit under the message box** (requested: "I
  think we have enough room to add the 4 favorite ai agents to the bottom of
  the agent chat box for a quick swap... just like they appear on the
  conversation tab"). Same four, same setting as the Conversations tab, so
  changing your favourites changes both places. The client you are talking to
  is lit and does nothing when tapped; tapping another starts a fresh chat with
  it in the same project — a conversation lives inside its own client's
  session, so a half-finished thread cannot be handed from one to another.

---

## [4.4.2] - 2026-08-03

### Fixed
- **Steps showed the shell, not the command** (reported: "showing me nonsense
  instead of meaningful conversation"). Codex runs everything through a login
  shell, so every step read `$ /bin/bash -lc "..."` — the wrapper, the
  quoting and the escapes all on screen, with the real command buried. The
  wrapper is now stripped and the shell's escaping undone, so a step reads
  `$ magick icon.png -resize 44x44 out.png`. A multi-line script shows its
  first line and says there is more; anything that is not a shell command is
  left exactly as it was.

---

## [4.4.1] - 2026-08-03

### Fixed
- **The Art button was missing on projects full of art.** 4.4.0 added the
  has-pictures flag as an optional field with a default of "no". The app
  rebuilds a filtered copy of the file list before drawing it, and that copy
  never passed the flag along — so every project reported "no pictures" no
  matter what was in it. The field is now required, which means the compiler
  refuses any future copy that forgets it.

---

## [4.4.0] - 2026-08-03

### Changed
- **The Art view only appears when a project has art** (requested: "can we
  make the app smart enough to know if there are images within a project or
  not? and it ONLY appears if there are"). A button that opens an empty view
  is clutter on a project that is pure code. Crews now notices pictures while
  it walks the project — before the view filter, so the answer holds even in
  Code view where images are hidden — and offers the button only when it found
  some. It costs nothing extra: the walk was already looking at every file.
  Two deliberate exceptions: a view you are already standing in never
  disappears from under you, and a walk cut short by the entry cap assumes
  there IS art, since offering a view that turns out empty is a smaller wrong
  than hiding pictures a project really has.

---

## [4.3.9] - 2026-07-31

### Fixed
- **A dragged file reached file managers but not web pages** (reported: "it
  drags but not to meshy.ai... the whole point was to get it over to meshy. or
  any where"). The drag carried only the file's PATH. A file manager is happy
  with that — it copies the file itself — but a web upload box reads the
  dropped BYTES, so the drop arrived as nothing. The file's contents now
  travel with it, announced under its own type, and are only read if something
  actually accepts the drop.

---

## [4.3.8] - 2026-07-31

### Added
- **Drag a file out of Crews into anything else.** A file in the project list
  can now be dragged onto the desktop, into Dolphin, or into any app that
  takes files — it arrives as a real file, not a path in a text box. The same
  gesture still moves it between Crews's own folders, so one drag serves both.

---

## [4.3.7] - 2026-07-31

### Added
- **Drag a file onto a folder to move it** (requested: "I need to be able to
  drag them to a folder from crews"). Files drag, folders light up as you pass
  over them, and the tree updates the moment the move lands. A Godot `.import`
  sidecar travels with its file, since leaving one behind points the engine at
  a file that is no longer there. The move refuses to leave the project and
  refuses to replace an existing file — a drag should not be able to
  overwrite something by accident.

---

## [4.3.6] - 2026-07-31

### Fixed
- **Files an agent wrote by running a script were invisible** (reported: "I've
  yet to ever see any live coding or workings"). The viewer only lit up a file
  when a tool NAMED it — a Read, a Write, or a Bash `>` redirect — so an agent
  that does its real work through a script or a converter showed nothing at
  all. Crews now notes the project's file times when a command starts and
  reports whatever actually changed when it ends, however the write was made.
  Build output, dependencies and engine caches are skipped, and a command that
  touches thousands of files reports the newest few rather than flooding the
  view.

---

## [4.3.5] - 2026-07-31

### Fixed
- **A working agent looked frozen** (reported: "I've asked crews to work, I see
  NO movement"). The chat showed one word — "Working..." — for the whole turn,
  even while the agent was reading files, running commands and writing images.
  The steps existed the entire time; they were parked behind the Work Log
  toggle. The last few now show inside the running card itself.
- **Ctrl+scroll zoom did nothing in a project chat** (reported: "I've also
  lost my chat box ctrl wheel zoom"). The zoom was wrapped around the
  Conversation and Work Log panes only, so it silently stopped working once
  project chats became where the work happens. The project chat column now
  gets the same wrapper, driven by the same setting.
- **A project's pictures had nowhere to be seen** (reported: "even though it
  did that work....i dont see it"). An agent wrote three ship PNGs and none
  appeared: Code filters images out, Docs is words, and All buries them among
  1200 entries. There is now an **Art** view beside Code/Docs/All that shows
  only pictures. Crews could already draw an image once you clicked it — the
  tree was what hid them.
- **A finished turn hid what it did.** Its steps were only reachable through
  the Work Log toggle. Every reply now carries a "N steps" line that expands
  to the list, collapsed by default so the answer stays what you read first.
- **Images sat on "Loading…" forever.** The live file panels decide what to
  draw from the preview TEXT, and an image has none — so opening the three
  finished ship PNGs showed three panels that never resolved. Images now
  render as pictures, zoomable, instead of waiting for words that never come.
- **The steps list showed the plumbing.** A running turn listed
  `rate_limit_event` JSON, `tool_progress` heartbeats and the agent's own
  prose beside its real actions (reported: "it shouldn't be showing me all
  this work log crap"). Only tools, commands and file touches count now, and
  each step names the file it touched — "Read ship-concept1.jpeg", not "Read".

### Changed
- **Greener green.** The phosphor text was washed out; red and blue come down
  (133→92, 157→133) with green still full, so it reads as a stronger colour
  rather than a brighter one (reported: "too faded").

---

## [4.3.4] - 2026-07-31

### Fixed
- **The project pane flashed empty before it filled** (reported: "the
  slightest split delay from a blank project format to the open project").
  The file tree needs one thing — the project root — and the app already read
  that from its boot file before the first frame. The fetch was still queued
  behind `/app-state` and `/projects`, two calls it does not depend on, so the
  pane sat empty for three round trips instead of one. It now starts the
  moment the bridge token loads, alongside them.

---

## [4.3.3] - 2026-07-28

### Fixed
- **The app rewrote 12 session files on every single start, forever.** The
  startup repair pass reported "repaired 12 sessions" every time it ran,
  because it wrote each one back with an identical value and called that a
  repair — a chat whose transcript genuinely exceeds the model's limit tripped
  the same check on the next pass. Two costs: 3.8s of startup work that
  changed nothing, and rewriting the files changed their timestamps, which
  threw away the saved session list on every restart. A repair that changes
  nothing is no longer counted as one.
- **Checking for a new version blocked the window.** It asked the update
  address over the internet while the app waited — 0.27s on a good
  connection, unbounded on a bad one. It now answers instantly with what is
  already known and checks in the background. Pressing Install still does a
  live check, because the download address and checksum must be current.
- **Counting each project's chats was redone on every request.** It walked
  every stored session and summarised it — 0.16s, which was the entire cost of
  drawing the project list — on every call, and again after any restart. It
  now remembers what each session file counts toward, so only files that
  actually changed are read: measured 0.16s to 0.02s, with the totals checked
  against a full walk.
- **Sending one message re-summarised every session.** The session list was
  cached as a single block, so writing any one session file rebuilt all 107
  rows: 0.126s on the path that runs after every message. Each row is now
  remembered against its own file, so one write costs one row — measured
  0.126s to 0.016s, and the endpoint went from 0.14s to 0.02s.
- **Reopening after a chat re-read all 360 stored sessions.** The list was
  saved as a single block, so one changed file threw the whole thing away and
  the app re-read and re-summarised everything before it could show a row —
  0.26s. It now remembers what each file contributed, so a restart reads only
  the files that actually changed: measured 0.26s to 0.03s.
- **Codex models newer than gpt-5.5 were unusable.** Even where the dropdown
  offered `gpt-5.6-sol`, every turn was rewritten back to `gpt-5.5` on the way
  out, because the launcher checked a second, hand-typed list of "allowed"
  models that nobody had updated. That list is gone; a launch is now checked
  against what the installed client actually reports.
- **Two screens, two different model lists.** Conversation read the discovered
  models while Projects and every fresh start read a hardcoded table that also
  left Gemini out entirely, so a model could be present in one place and
  missing in another. There is one list now, and every screen reads it.
- **Retired models kept being offered.** Codex marks `gpt-5.4` and
  `gpt-5.4-mini` hidden and drops them from its own picker; Crews still listed
  them. Hidden models are no longer offered, but a chat already using one keeps
  working.
- **Effort levels were wrong for most models.** One list was applied to every
  model of a client. GPT-5.6-Sol supports `max` and `ultra` and was offered
  neither; Haiku 4.5 supports no effort at all and was offered all of them.
  Effort now follows the selected model.
- **Projects' New chat had no model or effort choice** — it asked which client
  and then took a default. It offers the same three choices Conversation does.

### Added
- **One Updates panel, one button, one list.** Crews, the client
  CLIs and their models were three separate cards with three separate buttons —
  so "check for updates" meant three presses and it was easy to do two and
  think you were current. **Check for updates** now does all three and lists
  everything it found underneath, newest findings first.
- **It scans when you open Options.** The panel used to greet you with "No
  client update data yet. Scan to check clients." — asking you to press a
  button to see something it could have gone and found.
- **A model newly installed on this computer shows up on the next check.**
  A fresh `ollama pull`, or a CLI update that brought new models, is picked up
  by the button — the check forces a re-read rather than trusting a cache.
  This is the supported way to pick up a new model; no Crews release needed.
- Each client's model list says whether it came from the client or is Crews's
  built-in backup.
- **Model dropdowns show real names** — `GPT-5.6-Sol`, `Fable 5`, `Opus 5` —
  matching what each client's own `/model` screen shows. The name and the value
  sent to the client come from the same catalog entry, so they can't drift.
- **A backup list is now marked as one**, in Options and on the dropdown
  itself. A stale list that looked identical to a live one is the reason
  gpt-5.6 stayed missing without anyone being able to see why.
- **Custom… checks the name you type.** It used to store anything — a typed
  `birdaloo` was accepted and only failed later, at launch. An unknown name is
  now reported against the client's real list; you can still force it, but as a
  second, deliberate press.

- **Codex file edits are visible again.** A 19-minute Codex turn applied 20
  patches across 6 files and the window showed nothing the whole time. Three
  causes, all fixed: the `file_change` event carried no `file_path`, so the
  code pane — which follows the agent by that field — never opened what was
  being edited (it was only ever set on the Claude path); the work-log line was
  raw JSON instead of "Edited App.tsx"; and nothing fired until the edit was
  already finished. Edits now announce on start and on completion, the same way
  commands already did.
- **Token counts on a message are that message's, not the whole thread's.**
  A short question read "349.8k in", and earlier "6153.6k in". Codex reports a
  RUNNING TOTAL for the whole thread in both places Crews read — the live tick
  and `turn.completed` — so every message showed everything before it added
  up. Measured on one thread with two one-word turns: turn 1 in=16,674, turn 2
  in=34,129, which is turn 1 plus turn 2. The stored history shows the same
  shape, turn figures that only ever climb (4.1M, 4.4M, 6.8M, 7.1M, 8.3M).
  Each turn's own cost is now worked out by subtracting what the thread had
  already used; the running total is kept alongside, never as the message
  figure. A thread reset can't produce a negative.
- **Cache re-reads no longer report as zero.** Codex names the field
  `cached_input_tokens` and Crews only knew Claude's `cache_read_input_tokens`,
  so every Codex turn showed no cache at all. In the session above, 97% of the
  input was cache — invisible, which is what made the raw number look
  impossible.

- **Claude turns now show the cost Claude itself calculated.** The CLI returns
  `total_cost_usd` for every turn and Crews ignored it, pricing the turn from
  its own rate table instead — which excludes cache-creation tokens. Measured
  on a real haiku turn: Crews said $0.0021, the CLI said $0.0184. **8.8x low**,
  because 7,864 cache-creation tokens were the bulk of the cost. The reported
  figure is now used verbatim, and an exact cost is no longer labelled "Est.".
- **Codex turns show plan usage instead of an invented price.** Codex bills
  against a plan, and its embedded catalog carries no price fields at all, so
  a dollar figure could only come from hand-typed rates. It does report plan
  consumption on every step — that is what's shown. For reference, the session
  that displayed "6153.6k in" moved the plan meter by 0.
- **The whole-session total was compounding on Codex.** It sums each turn's
  usage — correct only now that turns report their own spend. While Codex was
  reporting the thread's running total on every turn, summing those compounded
  them. The session line also carries cost now: costs add across turns, while
  plan usage is a level and takes the latest reading rather than being summed.
- **A reloaded turn kept its cost and plan figures.** Both are reported once,
  on the usage event, and weren't being written to the turn record — so they
  vanished on reload.
- **The tool count counted the wrong thing.** "Tools 59" was every work-log
  entry — including the agent's own reasoning and reports — under a label
  reading "Tools". That Codex turn made 64 tool calls. It counts tool calls now.

- **A Tools panel with real on/off switches.** Options lists every MCP server
  each client can reach — read from that client's own config, so one added or
  removed outside Crews appears by itself — with a switch per server. Claude's
  are enforced through the config Crews already passes it; Codex's through
  `-c mcp_servers.<name>.enabled=false`, verified against `codex mcp list`
  showing the server flip to "disabled". A server that hangs a client's
  startup is shown as permanently off rather than given a switch that lies.
- **The switches are global, and the panel says why.** Leaving servers
  connected was measured, not assumed: all three on this machine — including
  Godot's ~200 tools — add **105 prompt tokens per turn**, identical across
  repeated runs, because the clients only load a tool's details when they use
  it. The panel states that, so nobody switches things off hoping to save
  money. Switch them off for noise or risk instead.
- **The delegation policy was tuned for the wrong generation of models.** It
  was written for models that under-used subagents; the current ones delegate
  readily, verify their own work unasked, and write long. "Verify the worker's
  result" is now removed — on these models it produces redundant passes, not
  better ones. Added instead: the cost of delegating stated plainly, one worker
  by default, never delegate a review of your own work, commit to a delegation
  rather than redoing it, launch parallel workers in one message, scope
  discipline, and lead with the outcome. The honesty requirement stayed — not
  claiming unverified work as done is a reporting rule, not extra checking.

- **Crews is usable ~45x sooner after a restart.** The bridge took 9.83s to
  answer its first request; it now answers in 0.22s, and the app's whole
  opening burst finishes in 1.1s. Three things were in the way:
  five seconds of session housekeeping ran before the socket even opened;
  those same passes then starved the first requests once backgrounded, because
  Python threads share one interpreter (measured: 4.70s with them running
  against 0.22s without); and the client model catalogs were re-scanned from
  ~475MB of binaries on every single start. Housekeeping and the model scan now
  wait for the launch burst to finish, and parsed catalogs persist to disk
  keyed by each file's own fingerprint — 4.48s cold, 0.00s from the saved copy,
  and an updated client still rescans.

- **The project pane no longer appears empty and then fills in.** The session
  index and the project list were awaited one after the other, and only then
  could the file tree start — so the pane painted before it had anything to
  show. The two lists now load together, and the tree starts the moment the
  project list lands (it only takes ~50ms; it just could not begin until both
  had finished).
- **Background housekeeping keeps out of the way.** It waits five seconds —
  comfortably past the app's whole 1.09s launch burst — and pauses briefly
  every 20 sessions while it works. Run flat out it tripled response times
  while active: the same launch calls took 3.62s against 1.16s on a settled
  bridge, because Python threads share one interpreter.

- **The project file header no longer overflows in a narrow pane.** The
  Code/Docs/All buttons are intrinsically ~260px and the row gave them no
  room, so a 300px pane overflowed by 49px. They can now give up space they
  don't have; at a normal width nothing changes, because the fit only ever
  shrinks. This was the last failing test — both suites are green.

- **The project list loads in a twentieth of the time.** Both the session list
  and the project list re-read and re-parsed every stored session on every
  call. `ui_session_summary()` had always known how to read a precomputed
  `_crews_summary` "so the list view never re-parses tens of MB to render one
  row" — but nothing ever wrote one, so the saving never happened. Of 359
  stored sessions totalling 247MB, the 20 over the cache limit hold 221MB of
  it, and all of them were re-parsed every time. Oversized sessions are now
  cached without their transcript, with those summary fields precomputed, and
  the listings are byte-for-byte identical to before.

      /projects   0.50s -> 0.06s
      /sessions   0.53-0.87s -> 0.16s

### Changed
- Model and effort lists are read from each installed client's own registry
  (Claude's bundle, Codex's native binary, Gemini's bundle) rather than scraped
  out of `--help` text, which only ever carried examples. Claude's `haiku` was
  missing from that scrape entirely.
- A new Codex chat starts on whatever Codex ranks first in its own catalog, so
  the default follows releases instead of needing a code edit. Claude still
  defaults to `opus` on purpose — `fable` is the top entry but the pricier one.

## [4.3.2] - 2026-07-25

### Added
- **The AppImage updates itself.** Options → Check for updates now offers
  **Install version X** when you run the AppImage: it downloads the published
  build, checks it against the checksum published with the release, swaps it in
  and keeps your old version beside it as `.previous`. It refuses while a chat
  is working. `.deb` and tarball installs still get a download link, because
  packaged installs belong to your package manager.
- **Your data** panel in Options, in plain words, with a button that opens the
  folder everything is stored in.
- `publish-release.sh` — the only thing that makes a version public. Versions
  bumped in a working copy reach nobody until it runs.

### Fixed
- **Agent CLIs are now found wherever they are installed.** The client update
  panel assumed `~/.local/bin` and `~/.npm-global/bin`; a machine with Codex in
  `/usr/local/bin` or claude from a package showed nothing. Every client binary
  is resolved against the real PATH.
- Release packages no longer embed the builder's home directory. Compiled
  Flutter artifacts record the path they were built from, so the packaging
  script now builds from a neutral folder.

---

## [4.3.0] - 2026-07-25 — First public beta

The first build packaged for other people's machines.

### Added
- **Packages**: portable **AppImage**, **.deb**, and a **tarball** with a
  per-user install script (background service included). Each bundles the
  Python bridge next to the UI, so one download runs.
- **Update check** in Options: tells you when a newer version is published.
  It never downloads or installs by itself.
- **Live typing view** — an agent's file writes stream into the viewer as they
  are generated, before they reach disk.
- **Split viewer** — 2 files side by side, 3 with one across the bottom, 4 in a
  grid, following whatever the agent touches.
- **Restore points** for manual edits, with a before/after diff shown before
  anything is reverted. The untouched original is kept permanently.
- **Live cost readout** — tokens in, out, cache and tool spend during the turn,
  with a click-through breakdown of which tools ran.
- **Per-message model and effort**, including for queued messages.
- **Project self-awareness** — a project chat knows which project and folder it
  is in, and that a viewer is following its file access.
- **Local models get tools** — file, shell and app access for Ollama models
  behind the same safety gates, including qwen3-coder's tool dialect.

### Security
- The viewer can only write inside registered projects, and refuses protected
  paths (ssh keys, cloud config, `.env`, keyrings, agent auth files).
- Credential globs are depth-anchored, so a search started above your home
  folder cannot surface auth files.
- File writes preserve permissions and are atomic.
- Editor backups are excluded from your project's git history.

### Performance
- Turn events no longer rewrite the entire chat file on every tool call.
- Session lists are cached by file timestamp, with very long transcripts kept
  out of memory.

### Fixed
- A failed save could hold a chat's turn slot until restart.
- An update check could silently block other chats of the same client.
- Two states could leave the project pane or file viewer stuck loading.
- The editor could overwrite a file an agent wrote while you were typing; it
  now asks.
- Syntax colouring could show stale text after a same-length edit.
- A taken port now explains itself instead of printing a traceback.

---

Earlier history predates the public beta and is not included here.
