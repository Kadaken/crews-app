// The logic behind Crews, with no interface in it.
//
// Split out of main.dart on 25 August 2026, when two files held 45,759 of the
// project's 64,049 lines and nobody could reasonably be asked to help with
// either of them. These are the functions the tests already treat as the unit
// worth testing: what a step should say in plain words, whether arriving text
// may move the view, what to do with a reply that never came.
//
// A `part`, not an import, deliberately. This file shares main.dart's library,
// so private names still resolve and not one call site had to change. This
// commit MOVES code and alters none of it.
part of 'main.dart';

String _readingFont(String fallback) =>
    _readingFontChoice.isEmpty ? fallback : _readingFontChoice;

/// Faces do not agree on how tall a letter is at a given size. VT323 in
/// particular draws small for its em, so at the app's normal size it would come
/// out noticeably tinier than everything else. Nudge the size per face so
/// switching font does not silently change how big the text reads.
double _readingFontSize(double base) => switch (_readingFontChoice) {
  'VT323' => base * 1.30,
  'Comic Neue' => base * 1.06,
  'Lexend' => base * 0.98,
  _ => base,
};

/// A saved pick is only honoured if it is still one we ship — otherwise a font
/// removed in a later version would leave the app asking for a face that no
/// longer exists and silently falling back to whatever the machine has.
String readingFontFromPreferences(Map<String, dynamic> preferences) {
  final raw = '${preferences['reading_font'] ?? ''}'.trim();
  for (final (value, _) in _readingFontOptions) {
    if (value.isNotEmpty && value == raw) return raw;
  }
  return '';
}

/// Everything here is bundled with the app, so a pick still works on a machine
/// that has none of them installed. Comic Sans itself is Microsoft's and cannot
/// legally ship inside an app — Comic Neue is the open face with the same
/// friendly shape.
String existingCwdForNewSession(
  CrewsSession? current,
  String appCwd, {
  String? home,
}) {
  final candidates = [current?.cwd, current?.projectRoot, appCwd, home];
  for (final candidate in candidates) {
    final path = (candidate ?? '').trim();
    if (path.isEmpty) continue;
    try {
      if (Directory(path).existsSync()) return path;
    } catch (_) {
      // Ignore inaccessible stale paths and keep looking for a valid cwd.
    }
  }
  return appCwd.trim().isNotEmpty ? appCwd : (home ?? '');
}

/// [configRoot], when given, is the already-resolved config directory (see
/// [crewsConfigDirectory] in platform_paths.dart) -- honouring
/// `CREWS_CONFIG_DIR` so a repo build's scratch workspace lands under its
/// own isolated root, not the installed app's real one. Callers that omit it
/// keep today's home-derived default unchanged.
String freeChatCwdForNewSession(
  String appCwd, {
  String? home,
  String? configRoot,
}) {
  final cleanConfigRoot = (configRoot ?? '').trim();
  if (cleanConfigRoot.isNotEmpty) {
    final scratch = Directory('$cleanConfigRoot/workspace');
    try {
      scratch.createSync(recursive: true);
      return scratch.path;
    } catch (_) {
      // The bridge independently enforces this scratch root. Returning an
      // empty cwd is safer than falling back to the user's whole home.
    }
    return '';
  }
  final cleanHome = (home ?? '').trim();
  if (cleanHome.isNotEmpty) {
    final scratch = Directory(
      '$cleanHome/.config/crews/workspace',
    );
    try {
      scratch.createSync(recursive: true);
      return scratch.path;
    } catch (_) {
      // The bridge independently enforces this scratch root. Returning an
      // empty cwd is safer than falling back to the user's whole home.
    }
  }
  return '';
}

/// The words in a message, split the same way project vocabularies are
/// built (separators and camelCase), so the two sides always agree.
Set<String> messageTerms(String text) {
  final words = <String>{};
  for (final piece in text.split(RegExp(r'[^A-Za-z0-9]+'))) {
    if (piece.isEmpty) continue;
    for (final match in RegExp(
      r'[A-Z]+(?![a-z])|[A-Z][a-z0-9]*|[a-z0-9]+',
    ).allMatches(piece)) {
      final word = match.group(0)!.toLowerCase();
      if (word.length < 3 || int.tryParse(word) != null) continue;
      words.add(word);
    }
  }
  return words;
}

/// How well a message matches one project's vocabulary.
double projectMatchScore(Set<String> terms, Map<String, double> vocabulary) {
  var total = 0.0;
  for (final term in terms) {
    total += vocabulary[term] ?? 0;
  }
  return total;
}

/// The project a message fits better than the one it was typed in, or ''.
///
/// This is a COMPARISON, not a keyword list. "the number meter is too long,
/// truncate the dollar amount" names no project, but scores far higher for
/// Adcap Meter than for the Auto Clicker chat it was typed into. A message
/// that genuinely belongs here scores highest here, so nothing is said. A
/// message with no distinctive words at all scores zero everywhere and is
/// also left alone — guessing would be worse than silence.
///
/// [minScore] keeps faint coincidences quiet; [margin] means another project
/// must be clearly ahead, not merely ahead.
String betterProjectForMessage({
  required String text,
  required String currentRoot,
  required List<CrewsProject> projects,
  double minScore = 2.0,
  double margin = 1.5,
  int minTerms = 2,
  // A word this rare belongs to one project and nowhere else — "adcap",
  // "godot", "wayland". One of those is not a coincidence, so it counts on
  // its own. Reported: "what were my profits in adcap?" went straight into
  // the Auto Clicker chat because "adcap" was the only match and the
  // two-word rule suppressed it.
  double decisiveTermScore = 3.0,
}) {
  final terms = messageTerms(text);
  if (terms.isEmpty) return '';
  var homeScore = 0.0;
  for (final project in projects) {
    if (project.root == currentRoot) {
      homeScore = projectMatchScore(terms, project.vocabulary);
      break;
    }
  }
  var bestName = '';
  var bestScore = 0.0;
  var bestHits = 0;
  var bestTopTerm = 0.0;
  var bestTopTermWord = '';
  for (final project in projects) {
    if (project.root == currentRoot || project.root.isEmpty) continue;
    final score = projectMatchScore(terms, project.vocabulary);
    if (score > bestScore) {
      bestScore = score;
      bestName = project.label;
      bestHits = terms.where(project.vocabulary.containsKey).length;
      bestTopTerm = 0;
      bestTopTermWord = '';
      for (final term in terms) {
        final weight = project.vocabulary[term] ?? 0;
        if (weight > bestTopTerm) {
          bestTopTerm = weight;
          bestTopTermWord = term;
        }
      }
    }
  }
  // One COMMON word in common is a coincidence, and interrupting on it would
  // train the owner to click through without reading. One word that belongs
  // to a single project is not — that alone is enough.
  //
  // "Belongs to a single project" has to be CHECKED, not assumed from the
  // weight. Weight measures rarity across the whole corpus, and a word can be
  // rare overall while still sitting in two vocabularies: measured on the real
  // project list, 31 terms score 3.0+ in two or more projects — flutter,
  // bridge, composer, effort, pane, market, research, cmake, audio, cargo.
  // Every one of those was skipping the two-word rule and raising a warning on
  // its own, which is the interruption the comparison exists to avoid
  // (reported: "it regularly tells me I'm sending the wrong chat to the wrong
  // project and it's not correct... it's been interfering with me"). Requiring
  // the word to appear in exactly one vocabulary keeps the case the override
  // was added for — "what were my profits in adcap?", where "adcap" is in
  // Adcap Meter and nowhere else — and drops the 31 that were never decisive.
  final decisive =
      bestTopTerm >= decisiveTermScore &&
      bestTopTermWord.isNotEmpty &&
      projects
              .where(
                (project) => project.vocabulary.containsKey(bestTopTermWord),
              )
              .length ==
          1;
  if (!decisive && bestHits < minTerms) return '';
  if (!decisive && bestScore < minScore) return '';
  if (bestScore < homeScore * margin) return '';
  return bestName;
}

/// The other project a message points at, or '' when it stays home.
///
/// A project chat is scoped to one folder, but nothing stopped a message
/// meant for another project from being sent into it — and the agent then
/// went and edited that other project's files (reported: "I accidentally
/// gave the auto clicker project chat instructions for the Adcap meter app
/// and it actually did it").
///
/// Matches another project's absolute path, or its name as a whole phrase.
/// Deliberately conservative: a bare word that happens to appear in prose
/// must not block a legitimate message, so single-word names shorter than
/// four characters are ignored.
String crossProjectMention({
  required String text,
  required String currentRoot,
  required List<CrewsProject> projects,
}) {
  final message = text.toLowerCase();
  if (message.trim().isEmpty) return '';
  final home = currentRoot.toLowerCase();
  // Two registered folders can carry the SAME name — a private notes folder
  // and the repo can both be called "Crews". Matching the twin
  // produced 'This chat belongs to "Crews", but your message
  // mentions "Crews"', which names the project you are
  // already in and cannot be acted on (reported: "it regularly tells me I'm
  // sending the wrong chat to the wrong project and it's not correct").
  // A name that is also this chat's own name says nothing, so it is skipped.
  var homeName = '';
  for (final project in projects) {
    if (project.root.toLowerCase() == home) {
      homeName = project.name.trim().toLowerCase();
      break;
    }
  }
  for (final project in projects) {
    final root = project.root.toLowerCase();
    if (root.isEmpty || root == home) continue;
    if (message.contains(root)) return project.name;
    final name = project.name.trim().toLowerCase();
    if (name.length < 4) continue;
    if (homeName.isNotEmpty && name == homeName) continue;
    final pattern = RegExp(
      '(?<![a-z0-9])${RegExp.escape(name)}(?![a-z0-9])',
      caseSensitive: false,
    );
    if (pattern.hasMatch(message)) return project.name;
  }
  return '';
}

/// Setup re-asks on this many later opens before it stops offering itself.
/// Mirrors ONBOARDING_MAX_DEFERRALS in the bridge.
ClientSetupStatus onboardingClientStatus(AgentOption? option) {
  if (option?.key == 'antigravity') {
    // Detecting the executable is not the same as being ready: agy still
    // needs its own one-time Google sign-in, so this can never say "Ready"
    // merely because the binary exists.
    if (!option!.connected) {
      return const ClientSetupStatus(
        ClientSetupKind.missing,
        'Not found · install Antigravity CLI',
      );
    }
    return const ClientSetupStatus(
      ClientSetupKind.detected,
      'Found · run agy once to sign in',
    );
  }
  if (option == null || !option.connected) {
    return const ClientSetupStatus(ClientSetupKind.missing, 'Not found');
  }
  if (option.key == 'ollama') {
    final models = option.models.where((model) {
      final value = model.trim().toLowerCase();
      return value.isNotEmpty && value != 'default' && value != 'auto';
    }).toList();
    if (models.isEmpty) {
      return const ClientSetupStatus(
        ClientSetupKind.attention,
        'Installed · start Ollama and pull a model',
      );
    }
    return ClientSetupStatus(
      ClientSetupKind.ready,
      'Ready · ${models.length} ${models.length == 1 ? 'model' : 'models'}',
    );
  }
  if (option.key.startsWith('custom-')) {
    return const ClientSetupStatus(
      ClientSetupKind.detected,
      'Command found · readiness not verified',
    );
  }
  return const ClientSetupStatus(
    ClientSetupKind.detected,
    'Found · sign-in not verified',
  );
}

/// Shown once, directly below the onboarding client list, so a stranger
/// without Antigravity yet sees exactly how to add it. Readable text, not
/// tooltip-only.
const String antigravitySetupGuidance =
    'To add Antigravity, install it from antigravity.google/docs/cli/install, '
    'run agy once to sign in, then choose Rescan.';

bool customClientCommandContainsInlineCredential(String command) {
  final credentialPatterns = <RegExp>[
    RegExp(
      r'(^|\s)--?[a-z0-9_-]*(api[-_]?key|access[-_]?token|auth[-_]?token|token|secret|password)(\s|=)',
      caseSensitive: false,
    ),
    RegExp(
      r'(^|\s)[a-z_][a-z0-9_]*(api[-_]?key|access[-_]?token|auth[-_]?token|secret|password)\s*=',
      caseSensitive: false,
    ),
    RegExp(
      r'''(^|[\s"'])(authorization|x-api-key)\s*[:=]\s*(bearer\s+)?\S+''',
      caseSensitive: false,
    ),
    RegExp(
      r'[?&][a-z0-9_-]*(api[-_]?key|access[-_]?token|auth[-_]?token|token|secret|password)=[^&\s]+',
      caseSensitive: false,
    ),
  ];
  return credentialPatterns.any((pattern) => pattern.hasMatch(command));
}

String defaultHandoffTitleForSource(String title) {
  final clean = title.trim();
  if (clean.isEmpty) return 'Continuation 2';
  final match = RegExp(r'^(.*?)(\d+)$').firstMatch(clean);
  if (match == null) return '$clean 2';
  final prefix = match.group(1) ?? '';
  final number = int.tryParse(match.group(2) ?? '') ?? 1;
  return '$prefix${number + 1}';
}

/// BUILD 37 (START 49 correction): the real post-spawn orchestration
/// boundary `_spawnWorker()` calls -- not just a target-selection helper,
/// but the thing that actually issues (or skips) the send, so a test that
/// exercises this function has proven a real call happened. Invokes
/// `sendPrompt` exactly once, with the correct target session and the
/// byte-exact `prompt`, only when `spawnResult.startNeeded` is true; is a
/// no-op (zero calls) for a deduplicated already-running/queued-without-seed
/// hit. Prefers the freshly reloaded `activeSession` over the possibly-stale
/// spawn response, but only when it is the same worker. Does not catch or
/// swallow a failure from `sendPrompt` -- it propagates to the caller's own
/// error handling, same as every other send.
Future<void> startSpawnedWorkerIfNeeded({
  required WorkerSpawnResult spawnResult,
  required CrewsSession? activeSession,
  required String prompt,
  required Future<void> Function(CrewsSession session, String text) sendPrompt,
}) async {
  if (!spawnResult.startNeeded) return;
  final worker = spawnResult.session;
  final active = activeSession;
  final target = (active != null && active.id == worker.id) ? active : worker;
  await sendPrompt(target, prompt);
}

/// Whether two client names mean the same client. "local" is what a session
/// records for Ollama, while the favourites list calls it "ollama" — without
/// this the lit chip would be wrong for every Ollama chat.
bool sameAgent(String a, String b) {
  String norm(String v) {
    final lower = v.trim().toLowerCase();
    return lower == 'local' ? 'ollama' : lower;
  }

  return norm(a) == norm(b) && norm(a).isNotEmpty;
}

/// One sampled point on the running-chat dot's three-second breathing cycle.
double tabStatusPulseValue(int step) {
  final wrapped = step % tabStatusPulseSteps;
  return (1 - math.cos((wrapped / tabStatusPulseSteps) * 2 * math.pi)) / 2;
}

EmberMotion emberMotionForDelta(double delta) {
  if (delta < -0.5) return EmberMotion.feed;
  if (delta > 0.5) return EmberMotion.quench;
  return EmberMotion.ignore;
}

// A border-locked, GPU-rendered melt front. It wraps only a scroll viewport;
// static headers, filters, composers, and toolbars must stay outside it.
/// Whether a document window should light up now. Pure, so the rule is
/// testable without pumping a real panel — the same treatment
/// [emberMotionForDelta] gets.
///
/// A change while a surge is already running does NOT restart it: during a live
/// write the content changes several times a second, and restarting would pin
/// the light in one corner instead of letting it travel.
bool surgeShouldStart({
  required Object? from,
  required Object? to,
  required bool running,
}) {
  if (running) return false;
  return from != to;
}

/// A light that runs around a document window's edge each time that document
/// changes — the sibling of the ember on the scroll edges. Sibling in cost
/// too: the controller only ticks while a surge is in flight, so an untouched
/// panel draws nothing and asks the engine for no frames.
///
/// Give it a [trigger] that changes whenever the content does. A change while a
/// surge is already running does NOT restart it from zero — during a live write
/// the content changes several times a second, and restarting would freeze the
/// light in place instead of letting it travel.
String _charCountLabel(int count) {
  if (count >= 1000000) return '${(count / 1000000).toStringAsFixed(1)}m chars';
  if (count >= 1000) return '${(count / 1000).toStringAsFixed(1)}k chars';
  return '$count chars';
}

String _previewLargeText(String text) {
  if (text.length <= _largeMessagePreviewChars) return text;
  return text.substring(0, _largeMessagePreviewChars).trimRight();
}

List<TerminalTextBlock> terminalTextBlocks(String text) {
  final blocks = <TerminalTextBlock>[];
  var inCode = false;
  for (final rawLine in text.replaceAll('\r\n', '\n').split('\n')) {
    final trimmed = rawLine.trim();
    if (trimmed.startsWith('```')) {
      inCode = !inCode;
      continue;
    }
    if (inCode) {
      blocks.add(TerminalTextBlock(TerminalTextBlockKind.code, rawLine));
      continue;
    }
    if (trimmed.isEmpty) {
      blocks.add(const TerminalTextBlock(TerminalTextBlockKind.blank, ''));
      continue;
    }
    if (RegExp(r'^(?:-{3,}|_{3,}|\*{3,})$').hasMatch(trimmed)) {
      blocks.add(const TerminalTextBlock(TerminalTextBlockKind.rule, ''));
      continue;
    }
    final markdownHeading = RegExp(r'^(#{1,6})\s+(.+)$').firstMatch(trimmed);
    final strongHeading = RegExp(r'^\*\*(.+)\*\*$').firstMatch(trimmed);
    if (markdownHeading != null || strongHeading != null) {
      blocks.add(
        TerminalTextBlock(
          TerminalTextBlockKind.heading,
          markdownHeading?.group(2) ?? strongHeading!.group(1)!,
        ),
      );
      continue;
    }
    final bullet = RegExp(r'^[-*]\s+(.+)$').firstMatch(trimmed);
    if (bullet != null) {
      blocks.add(
        TerminalTextBlock(TerminalTextBlockKind.bullet, bullet.group(1)!),
      );
      continue;
    }
    final numbered = RegExp(r'^(\d+)[.)]\s+(.+)$').firstMatch(trimmed);
    if (numbered != null) {
      blocks.add(
        TerminalTextBlock(
          TerminalTextBlockKind.numbered,
          numbered.group(2)!,
          marker: '${numbered.group(1)}.',
        ),
      );
      continue;
    }
    if (trimmed.startsWith('>')) {
      blocks.add(
        TerminalTextBlock(
          TerminalTextBlockKind.quote,
          trimmed.substring(1).trimLeft(),
        ),
      );
      continue;
    }
    blocks.add(TerminalTextBlock(TerminalTextBlockKind.paragraph, rawLine));
  }
  return blocks;
}

List<InlineSpan> _terminalInlineSpans(String text, TextStyle base) {
  final spans = <InlineSpan>[];
  final markup = RegExp(r'(\*\*[^*\n]+\*\*|`[^`\n]+`|\*[^*\n]+\*)');
  var cursor = 0;
  for (final match in markup.allMatches(text)) {
    if (match.start > cursor) {
      spans.add(TextSpan(text: text.substring(cursor, match.start)));
    }
    final token = match.group(0)!;
    if (token.startsWith('**')) {
      spans.add(
        TextSpan(
          text: token.substring(2, token.length - 2),
          style: base.copyWith(
            color: _text,
            fontWeight: FontWeight.w800,
            shadows: const [],
          ),
        ),
      );
    } else if (token.startsWith('`')) {
      spans.add(
        TextSpan(
          text: token.substring(1, token.length - 1),
          style: base.copyWith(
            color: _orange,
            backgroundColor: const Color(0x332C1A08),
            fontWeight: FontWeight.w700,
            shadows: const [],
          ),
        ),
      );
    } else {
      spans.add(
        TextSpan(
          text: token.substring(1, token.length - 1),
          style: base.copyWith(
            color: _accent,
            fontStyle: FontStyle.italic,
            shadows: const [],
          ),
        ),
      );
    }
    cursor = match.end;
  }
  if (cursor < text.length) spans.add(TextSpan(text: text.substring(cursor)));
  return spans;
}

String _relayTargetLabel(CrewsSession session) {
  final title = session.title.trim();
  final shortTitle = title.length <= 52
      ? title
      : '${title.substring(0, 49)}...';
  final project = session.projectLabel;
  return '${session.agentLabel} · $shortTitle · $project';
}

String relayDraftText({
  required CrewsSession target,
  required CrewsMessage message,
}) {
  // Found 2026-09-10 while fixing the same bug in the bubble's Copy button:
  // this read the message's RAW content, which is every earlier turn folded
  // into the bubble behind "said N things before this", not just the
  // current reply. Relaying a message with steps folded into it sent the
  // whole history to the target chat, the exact thing the copy-button fix
  // already closed for Copy. `foldRepeatedAnswers` is the same fold the
  // bubble itself displays; only ever called here for a FINISHED assistant
  // message (the relay button's own visibility rule), so it always applies.
  final raw = message.content.trim();
  final folded = foldRepeatedAnswers(raw);
  final content = folded.earlier.isEmpty ? raw : folded.current;
  return relayBodyForTarget(content, target.agent);
}

bool _relayDraftNeedsEdit({
  required CrewsSession target,
  required CrewsMessage message,
}) {
  return relayDraftText(target: target, message: message).length >
      _relayDraftCharLimit;
}

String _relayDraftTextForDialog({
  required CrewsSession target,
  required CrewsMessage message,
}) {
  final draft = relayDraftText(target: target, message: message);
  if (draft.length <= _relayDraftCharLimit) return draft;
  return [
    'Crews did not paste the full relay automatically because the source response is ${_charCountLabel(draft.length)}.',
    'Rewrite the exact instruction you want ${target.agentLabel} to receive, then Send Relay.',
    '',
    'Excerpt:',
    _previewLargeText(draft),
  ].join('\n');
}

String relayBodyForTarget(String content, String targetAgent) {
  final clean = content.trim();
  if (clean.isEmpty) return '';
  final marker = _relayMarkerForTarget(clean, targetAgent);
  if (marker == null) return clean;
  final body = clean.substring(marker.end).trim();
  return body.isEmpty ? clean : body;
}

String? relayHintedTargetAgent(String content) {
  final clean = content.trim();
  if (clean.isEmpty) return null;
  for (final agent in const [
    'codex',
    'claude',
    'hermes',
    'ollama',
    'gemini',
    'antigravity',
  ]) {
    if (_relayMarkerForTarget(clean, agent) != null) return agent;
  }
  return null;
}

RegExpMatch? _relayMarkerForTarget(String content, String targetAgent) {
  RegExpMatch? best;
  for (final alias in _relayAgentAliases(targetAgent)) {
    final escaped = RegExp.escape(alias);
    final patterns = [
      RegExp(
        r'\b(?:tell|send|relay)\s+' + escaped + r'\s+(?:this|that)\s*:?',
        caseSensitive: false,
      ),
      RegExp(r'\b(?:for|to)\s+' + escaped + r'\s*:', caseSensitive: false),
    ];
    for (final pattern in patterns) {
      final match = pattern.firstMatch(content);
      if (match != null && (best == null || match.start < best.start)) {
        best = match;
      }
    }
  }
  return best;
}

/// Which open tab the relay button should default to for [message], sent
/// from [source]. Checked in order:
///
/// 1. An explicit hint IN the message itself ("tell Codex this:") — the
///    owner's own words beat any guess.
/// 2. A deliberate Relay Mode pairing (`source.relayPartnerSessionId`) —
///    who the owner actually chose when Relay was set up, not a heuristic.
/// 3. The opposite of the source's own agent (Claude → Codex, Codex →
///    Claude) — the pairing this project has actually been run by hand all
///    night, as a fallback for chats that were never formally paired.
/// 4. Any other open tab on a different agent, then simply the first target.
CrewsSession defaultRelayTarget(
  CrewsSession source,
  CrewsMessage message,
  List<CrewsSession> targets,
) {
  final hinted = relayHintedTargetAgent(message.content);
  if (hinted != null) {
    final hintedTarget = targets.where((session) => session.agent == hinted);
    if (hintedTarget.isNotEmpty) return hintedTarget.first;
  }

  if (source.relayPartnerSessionId.isNotEmpty) {
    final partner = targets.where(
      (session) => session.id == source.relayPartnerSessionId,
    );
    if (partner.isNotEmpty) return partner.first;
  }

  final oppositeAgent = switch (source.agent) {
    'claude' => 'codex',
    'codex' => 'claude',
    _ => '',
  };
  if (oppositeAgent.isNotEmpty) {
    final oppositeTarget = targets.where(
      (session) => session.agent == oppositeAgent,
    );
    if (oppositeTarget.isNotEmpty) return oppositeTarget.first;
  }

  final differentAgent = targets.where(
    (session) => session.agent != source.agent,
  );
  return differentAgent.isNotEmpty ? differentAgent.first : targets.first;
}

/// One parsed Relay reply: `Start N` (a fresh thing to say) or
/// `Complete N` (closing the partner's open item), the block addressed to
/// the OTHER role, and an optional block addressed only to him -- never
/// sent to the other agent. `kind` is 'start' or 'complete'.
typedef ParsedRelayReply = ({
  String kind,
  int number,
  String toOther,
  String toUser,
});

/// Reported live 2026-09-11: a real Builder reply opened "To Architect: The
/// badge test task was already finished..." -- the content right on the
/// SAME line as the header, colon and all, instead of the header alone on
/// its own line. The old exact-line match required the header ALONE, so
/// this whole reply silently parsed as toOther/toUser both empty -- no
/// candidate, no forward button, with no sign anything had gone wrong.
/// This matches the header at the START of a line (optional leading/
/// trailing `**`, optional colon) and returns whatever text follows it on
/// that same line -- empty string when the header really is alone, same
/// as before.
String? _relayHeaderInline(String rawLine, String header) {
  // `[*:]*` (not `\*{0,2}:?`) so the decoration after the header can be
  // stars-then-colon ("To Builder:**"), colon-then-stars ("**To Builder:**"
  // -- the colon sits INSIDE the bolding), or nothing at all, in any mix.
  final pattern = RegExp(
    '^\\*{0,2}${RegExp.escape(header)}[*:]*\\s*(.*)\$',
    caseSensitive: false,
  );
  return pattern.firstMatch(rawLine.trim())?.group(1);
}

/// Pulls the Start/Complete number and the two addressed blocks out of one
/// reply from a paired (Relay Mode) chat. `role` is the reply's OWN role
/// ('architect' or 'builder') -- it decides which "To ..." header counts
/// as the other side ("To Builder:" for an architect, "To Architect:" for
/// a builder).
///
/// Reported live 2026-09-13: `stream_claude()` folds each visible working
/// message into the same buffer this parser receives, so a real reply can
/// carry narration ("Import succeeded...", "Verified...") ahead of its
/// protocol marker. Requiring the marker on the FIRST line made a valid
/// final handoff invisible whenever narration preceded it. The LAST line
/// that exactly matches the marker (after trimming) is authoritative --
/// this scans every line, keeps the last match, and parses the kind,
/// number, and addressed blocks only from that line onward. Everything
/// before it is working narration: still part of the sender's visible
/// message (this parser never rewrites or hides it), just outside the
/// forwarded payload. Returns null when no line matches at all -- same "no
/// recognized shape, no button" rule the rest of Relay Mode already
/// follows for a malformed reply.
///
/// Spec (2026-09-10 design doc, "Phase 3"):
///
///     Start 3
///
///     To Builder:
///     <what the other agent needs to do>
///
///     To you:
///     <optional, for him only -- never sent to the other side>
ParsedRelayReply? parseRelayReply(String content, String role) {
  final lines = content.trim().split('\n');
  if (lines.isEmpty) return null;

  final markerPattern = RegExp(
    r'^(start|complete)\s+(\d+)\s*$',
    caseSensitive: false,
  );
  var markerIndex = -1;
  RegExpMatch? headerMatch;
  for (var i = 0; i < lines.length; i++) {
    final match = markerPattern.firstMatch(lines[i].trim());
    if (match != null) {
      markerIndex = i;
      headerMatch = match;
    }
  }
  if (headerMatch == null) return null;
  final kind = headerMatch.group(1)!.toLowerCase();
  final number = int.parse(headerMatch.group(2)!);

  final otherHeader = switch (role) {
    'architect' => 'to builder',
    'builder' => 'to architect',
    _ => null,
  };

  var toOther = '';
  var toUser = '';
  String? section;
  final buffer = StringBuffer();

  void flush() {
    final text = buffer.toString().trim();
    if (section == 'other') toOther = text;
    if (section == 'user') toUser = text;
    buffer.clear();
  }

  for (final rawLine in lines.skip(markerIndex + 1)) {
    final otherInline = otherHeader == null
        ? null
        : _relayHeaderInline(rawLine, otherHeader);
    if (otherInline != null) {
      flush();
      section = 'other';
      if (otherInline.isNotEmpty) buffer.writeln(otherInline);
      continue;
    }
    final userInline = _relayHeaderInline(rawLine, 'to you');
    if (userInline != null) {
      flush();
      section = 'user';
      if (userInline.isNotEmpty) buffer.writeln(userInline);
      continue;
    }
    buffer.writeln(rawLine);
  }
  flush();

  return (kind: kind, number: number, toOther: toOther, toUser: toUser);
}

// BUILD 51: pure Relay-autopilot stop-state logic. No UI, no timers, no
// sending, no keep-awake -- this is only the deterministic decision of
// whether one more autopilot round may continue, built entirely on the
// existing parseRelayReply() contract above (reused exactly, never
// reimplemented). Wiring this into an actual send loop is a later build.

/// Every reason evaluateRelayAutopilotTransition can stop for. Stable and
/// machine-readable -- callers branch on this value, never on prose.
enum RelayAutopilotStopReason {
  /// The last marker doesn't parse at all, isn't a `Start N`/`Complete N`,
  /// or its addressed `toOther` block is empty/misdirected.
  malformedHandoff,
  ownerInput,
  coordinatorInput,
  unansweredQuestion,
  turnError,
  limitReached,

  /// Explicit whole-work completion (the [workComplete] input), NOT the
  /// literal `Complete N` marker word. Coordinator decision, 2026-09-17:
  /// a `Complete N` handoff is one role closing the current round for the
  /// other role to inspect -- it is deliverable like a `Start N` and does
  /// not by itself prove no audit work remains. This stop reason only
  /// fires when the caller explicitly says the whole crew's work is done.
  complete,
  paused,

  /// The same role just produced the same round number (or an older one)
  /// it already produced -- for either marker kind -- never advances
  /// state, never yields a second handoff.
  repeatedRound,
}

/// Per-role memory of the last deliverable round (`Start N` OR
/// `Complete N`) each side was accepted for, so a normal
/// `Architect Start N` followed by `Builder Complete N` (independent role
/// progress) is never misread as Architect repeating itself. Named
/// `LastRound`, not `LastStart` (BUILD 52 correction): it now tracks
/// progress for either deliverable marker kind, not only `Start`.
/// Immutable: every transition returns a new value, never mutates this one.
typedef RelayAutopilotState = ({
  int? architectLastRound,
  int? builderLastRound,
});

const RelayAutopilotState kInitialRelayAutopilotState = (
  architectLastRound: null,
  builderLastRound: null,
);

/// The result of one evaluation: continue-vs-stop, the reason (only set
/// when stopped), the parsed handoff (only set when continuing -- a
/// stopped decision NEVER carries a handoff, which is what makes "no
/// second send instruction on a repeat" structurally true rather than a
/// convention callers must remember), and the next immutable state.
class RelayAutopilotDecision {
  const RelayAutopilotDecision.stop(this.reason, this.state)
    : shouldContinue = false,
      handoff = null;

  const RelayAutopilotDecision.proceed(this.handoff, this.state)
    : shouldContinue = true,
      reason = null;

  final bool shouldContinue;
  final RelayAutopilotStopReason? reason;
  final ParsedRelayReply? handoff;
  final RelayAutopilotState state;
}

/// One deterministic transition. Pure: no send, no side effect, no I/O --
/// callers own turning `shouldContinue`/`handoff` into an actual send.
///
/// Precedence (documented, internal to this build; pause and explicit
/// human/Coordinator intervention beat an otherwise valid handoff, per
/// brief): paused > ownerInput > coordinatorInput > unansweredQuestion >
/// turnError > limitReached > workComplete > the parsed reply's own
/// content (malformed or repeated-round). Each input is an explicit
/// boolean/event -- never inferred by scanning the reply's prose.
///
/// BUILD 52 correction (Coordinator decision, 2026-09-17): both a valid
/// `Start N` AND a valid `Complete N` (role-correct, non-empty addressed
/// block) are deliverable handoffs now -- the literal marker word is no
/// longer overloaded as a signal that the whole crew's work is done.
/// [workComplete] is the one explicit input that actually stops the loop
/// for that reason.
RelayAutopilotDecision evaluateRelayAutopilotTransition({
  required String replyContent,
  required String role,
  required RelayAutopilotState state,
  bool ownerInputArrived = false,
  bool coordinatorInputArrived = false,
  bool hasUnansweredQuestion = false,
  bool turnErrored = false,
  bool limitReached = false,
  bool workComplete = false,
  bool pauseRequested = false,
}) {
  if (pauseRequested) {
    return RelayAutopilotDecision.stop(RelayAutopilotStopReason.paused, state);
  }
  if (ownerInputArrived) {
    return RelayAutopilotDecision.stop(
      RelayAutopilotStopReason.ownerInput,
      state,
    );
  }
  if (coordinatorInputArrived) {
    return RelayAutopilotDecision.stop(
      RelayAutopilotStopReason.coordinatorInput,
      state,
    );
  }
  if (hasUnansweredQuestion) {
    return RelayAutopilotDecision.stop(
      RelayAutopilotStopReason.unansweredQuestion,
      state,
    );
  }
  if (turnErrored) {
    return RelayAutopilotDecision.stop(
      RelayAutopilotStopReason.turnError,
      state,
    );
  }
  if (limitReached) {
    return RelayAutopilotDecision.stop(
      RelayAutopilotStopReason.limitReached,
      state,
    );
  }
  if (workComplete) {
    return RelayAutopilotDecision.stop(
      RelayAutopilotStopReason.complete,
      state,
    );
  }

  final parsed = parseRelayReply(replyContent, role);
  final isDeliverableKind =
      parsed != null && (parsed.kind == 'start' || parsed.kind == 'complete');
  if (!isDeliverableKind || parsed.toOther.isEmpty) {
    return RelayAutopilotDecision.stop(
      RelayAutopilotStopReason.malformedHandoff,
      state,
    );
  }

  final lastForRole = role == 'architect'
      ? state.architectLastRound
      : state.builderLastRound;
  // Reject the whole range this role has already passed, not just the
  // immediately previous number -- Start 5 -> Start 6 -> Start 5 must not
  // re-authorize the stale round 5 once state has moved on to 6. Applies
  // identically to Start and Complete: both advance the SAME per-role
  // round counter.
  if (lastForRole != null && parsed.number <= lastForRole) {
    return RelayAutopilotDecision.stop(
      RelayAutopilotStopReason.repeatedRound,
      state,
    );
  }

  final nextState = role == 'architect'
      ? (
          architectLastRound: parsed.number,
          builderLastRound: state.builderLastRound,
        )
      : (
          architectLastRound: state.architectLastRound,
          builderLastRound: parsed.number,
        );
  return RelayAutopilotDecision.proceed(parsed, nextState);
}

// BUILD 53: the one-open-round handshake, layered on top of BUILD 51's
// parser/policy and BUILD 52's transport. Pure and independent of
// RelayAutopilotState -- that state tracks each role's own last
// deliverable round for the malformed/repeated-round guard;
// RelayRoundState tracks whether a Builder round is currently open at
// all, which is a distinct, crew-wide fact neither role can see alone
// from its own last-round memory.

/// Which round-handshake event is being evaluated. `start`/`complete` are
/// the ordinary Architect-opens/Builder-closes handoffs; `auditClose` and
/// `overtakenClose` are the two explicit, non-inferred closing events --
/// never guessed from a reply's prose.
enum RelayRoundEventKind { start, complete, auditClose, overtakenClose }

/// Stable, machine-readable reason a round event was rejected -- callers
/// branch on this, never on the plain-text message.
enum RelayRoundRejectReason {
  roleWrong,
  roundAlreadyOpen,
  staleOrRepeatedRound,
  noOpenRound,
  wrongOpenRound,
  emptyAccount,
}

/// [openRound] is the Builder round currently awaiting a `Complete`, or
/// null when none is open. [lastClosedRound] is the highest round number
/// ever closed (by any of `Complete`, an audit self-close, or an
/// overtaken closure) -- a fresh `Start` must be strictly newer than it.
typedef RelayRoundState = ({int? openRound, int? lastClosedRound});

const RelayRoundState kInitialRelayRoundState = (
  openRound: null,
  lastClosedRound: null,
);

/// The result of one round-event evaluation. A rejected decision never
/// changes [state] -- the caller's prior state is always safe to reuse
/// for a retry.
class RelayRoundDecision {
  const RelayRoundDecision.accept(this.state)
    : rejected = false,
      reason = null,
      message = null;

  const RelayRoundDecision.reject(this.reason, this.message, this.state)
    : rejected = true;

  final bool rejected;
  final RelayRoundRejectReason? reason;

  /// One plain sentence, suitable for a later stop-reason bar -- not built
  /// here, but this is where its exact wording is decided once.
  final String? message;
  final RelayRoundState state;
}

/// One deterministic transition over the one-open-round contract. Pure:
/// no send, no I/O -- [RelayTransport.deliverRoundHandoff] is the effectful
/// caller that only sends anything once this accepts.
///
/// BUILD 53 correction (Architect return, 2026-09-17): `auditClose` and
/// `overtakenClose` are NOT the same shape. `auditClose` is a standalone
/// Architect audit result -- it may only run when no Builder round is
/// open at all, closing straight from the last-closed round forward.
/// `overtakenClose` is the opposite: it may ONLY close the exact
/// currently-open round. Neither invents a Builder handoff, and both
/// require [account] to be non-empty plain text -- never inferred from a
/// reply's prose. The crew rule this corrects: an audit self-close is a
/// standalone result, never a way to consume an open Builder round.
RelayRoundDecision evaluateRelayRoundEvent({
  required RelayRoundEventKind kind,
  required String role,
  required int number,
  required RelayRoundState state,
  String account = '',
}) {
  switch (kind) {
    case RelayRoundEventKind.start:
      if (role != 'architect') {
        return RelayRoundDecision.reject(
          RelayRoundRejectReason.roleWrong,
          'Only the Architect may open a round with Start.',
          state,
        );
      }
      if (state.openRound != null) {
        return RelayRoundDecision.reject(
          RelayRoundRejectReason.roundAlreadyOpen,
          'Round ${state.openRound} is still open; Start $number is rejected until it closes.',
          state,
        );
      }
      if (state.lastClosedRound != null && number <= state.lastClosedRound!) {
        return RelayRoundDecision.reject(
          RelayRoundRejectReason.staleOrRepeatedRound,
          'Start $number is not newer than the last closed round ${state.lastClosedRound}.',
          state,
        );
      }
      return RelayRoundDecision.accept((
        openRound: number,
        lastClosedRound: state.lastClosedRound,
      ));

    case RelayRoundEventKind.complete:
      if (role != 'builder') {
        return RelayRoundDecision.reject(
          RelayRoundRejectReason.roleWrong,
          'Only the Builder may close a round with Complete.',
          state,
        );
      }
      if (state.openRound == null) {
        return RelayRoundDecision.reject(
          RelayRoundRejectReason.noOpenRound,
          'Complete $number was rejected: no round is open.',
          state,
        );
      }
      if (number != state.openRound) {
        return RelayRoundDecision.reject(
          RelayRoundRejectReason.wrongOpenRound,
          'Complete $number does not match the open round ${state.openRound}.',
          state,
        );
      }
      return RelayRoundDecision.accept((
        openRound: null,
        lastClosedRound: number,
      ));

    case RelayRoundEventKind.auditClose:
      // A standalone Architect audit result -- never a way to consume an
      // open Builder round. If one is open, this rejects outright; an
      // overtaken closure is the event for that case.
      if (state.openRound != null) {
        return RelayRoundDecision.reject(
          RelayRoundRejectReason.roundAlreadyOpen,
          'An audit close cannot run while round ${state.openRound} is open; use an overtaken closure instead.',
          state,
        );
      }
      if (state.lastClosedRound != null && number <= state.lastClosedRound!) {
        return RelayRoundDecision.reject(
          RelayRoundRejectReason.staleOrRepeatedRound,
          'Audit close $number is not newer than the last closed round ${state.lastClosedRound}.',
          state,
        );
      }
      if (account.trim().isEmpty) {
        return RelayRoundDecision.reject(
          RelayRoundRejectReason.emptyAccount,
          'An audit close must say what was done.',
          state,
        );
      }
      return RelayRoundDecision.accept((
        openRound: null,
        lastClosedRound: number,
      ));

    case RelayRoundEventKind.overtakenClose:
      // May ONLY close the exact currently-open round.
      if (state.openRound == null || number != state.openRound) {
        return RelayRoundDecision.reject(
          RelayRoundRejectReason.wrongOpenRound,
          'An overtaken closure for $number does not match the open round.',
          state,
        );
      }
      if (account.trim().isEmpty) {
        return RelayRoundDecision.reject(
          RelayRoundRejectReason.emptyAccount,
          'An overtaken closure must say what was and was not done.',
          state,
        );
      }
      return RelayRoundDecision.accept((
        openRound: null,
        lastClosedRound: number,
      ));
  }
}

/// BUILD 53 correction: one stable, deterministic, opaque admission key
/// for a Relay handoff send -- derived from the exact target session, the
/// source message identity (the same [forwardKey] value already used for
/// Relay dedup), and the parsed marker's kind and number. Never time,
/// never a process-local counter, never random: the identical handoff
/// after a crash/restart produces the identical key, and changing any one
/// component changes it. Length-prefixed so no delimiter choice can make
/// two different inputs collide.
String relayHandoffAdmissionKey({
  required String targetSessionId,
  required String sourceMessageIdentity,
  required String kind,
  required int number,
}) {
  String part(String value) => '${value.length}:$value';
  return part(targetSessionId) +
      part(sourceMessageIdentity) +
      part(kind) +
      part(number.toString());
}

/// Project-root-relative path for one forwarded Relay Mode reply's full
/// text (2026-09-11 design: "if crews is going to orchestrate it... written
/// into the program automatically"). `fromRole` is the role that produced
/// the reply -- 'architect' or 'builder' -- and decides the other half of
/// the filename mechanically; no agent chooses this path.
String relayLogRelativePath({required String fromRole, required int number}) {
  final toRole = fromRole == 'architect' ? 'builder' : 'architect';
  return 'RELAY_LOG/$number-$fromRole-to-$toRole.md';
}

/// What actually lands in the partner's composer once a reply is forwarded:
/// the `Start N`/`Complete N` header stays -- "the number output really
/// needs to be visible in the displayed chat" -- plus the first paragraph
/// of the actual content, verbatim.
///
/// Reported 2026-09-11, watching it live: a bare "See RELAY_LOG/... for
/// full detail" with nothing else read as too thin next to a real example
/// he pointed at -- a relay round with real substance visible straight in
/// the chat (specific numbers, specific reasoning), not just a pointer.
/// "user needs immediate access to some basics." The first paragraph is the
/// basics; only content BEYOND it -- the part he was never going to read at
/// a glance anyway -- gets held back behind the RELAY_LOG pointer.
String relayForwardComposerText({
  required String kind,
  required int number,
  required String toOther,
  required String relayLogPath,
}) {
  final header = kind == 'complete' ? 'Complete $number' : 'Start $number';
  final splitAt = toOther.indexOf('\n\n');
  if (splitAt == -1) return '$header\n\n$toOther';
  final headline = toOther.substring(0, splitAt).trim();
  return '$header\n\n$headline\n\nSee $relayLogPath for full detail.';
}

List<String> _relayAgentAliases(String agent) {
  return switch (normalizeAgent(agent)) {
    'codex' => const ['codex'],
    'claude' => const ['claude', 'claude code'],
    'hermes' => const ['hermes'],
    'local' || 'ollama' => const ['ollama', 'local'],
    'gemini' => const ['gemini'],
    'antigravity' => const ['antigravity'],
    _ => [agent],
  };
}

String workerDropdownClosedLabel(
  String label,
  String item,
  Map<String, String> labels,
) => '$label ${labels[item] ?? item}';

String workerDropdownItemLabel(String item, Map<String, String> labels) =>
    labels[item] ?? item;

/// The gap between two columns of the project pane: the header strip runs
/// across the top of it, and the divider starts where that strip ends.
///
/// Two faults this replaces, both reported as "look how the lines don't meet,
/// now there's a little dash at the cross and the background ends at the line,
/// doesn't butt up as it should make everything flush and not overlapping":
///
///  * **the dash.** The divider used to run the full height, straight through
///    the header band, so it crossed the header's bottom border and left a
///    stub poking out of the horizontal line. The columns either side have no
///    vertical line inside their header, so neither does this. The horizontal
///    line runs unbroken and the divider butts up underneath it.
///  * **the background.** The header fill `0xE60D121B` is 90% opaque. Inside a
///    column it composites over that column's own `0xFF070C12`; over a bare
///    gap it landed a different shade, which is the seam that read as the
///    background stopping at the line. The same `0xFF070C12` is painted
///    underneath it here, so the result is identical to both neighbours.
///
/// [width] is the painted seam: 1 for a plain divider, 11 for the chat's
/// overflowing resize grip.
// The visible line belongs on the one real layout pixel, regardless of which
// side the chat occupies. Aligning it to an edge of the 11px overflowing grip
// painted it five pixels inside a neighbouring pane; the pane painted later
// then covered it completely (most visibly with chat on the right).
Alignment projectChatDividerAlignment(String _) => Alignment.center;

/// The first line that differs between two versions of a file, or -1 when they
/// are the same. Pure, so "point at what changed" is testable without a viewer.
///
/// A trailing addition reports the first new line rather than -1, so appending
/// to the end of a file still scrolls to the end of a file.
int firstChangedLine(String before, String after) {
  if (before == after) return -1;
  final oldLines = before.split('\n');
  final newLines = after.split('\n');
  final shared = oldLines.length < newLines.length
      ? oldLines.length
      : newLines.length;
  for (var index = 0; index < shared; index++) {
    if (oldLines[index] != newLines[index]) return index;
  }
  if (newLines.length > oldLines.length) return oldLines.length;
  if (oldLines.length > newLines.length) {
    return newLines.isEmpty ? 0 : newLines.length - 1;
  }
  return -1;
}

// Stateful ONLY for the fold state (v4.0.4 — reported: "I'd also like the
// ability to collapse and expand folders"). Collapsed dirs are tracked by
/// The ancestor folders (as relPaths) that must be open for [relPath] to be
/// visible in the tree. "a/b/c.dart" -> {"a", "a/b"}. Pure, so the reveal
/// rule is testable without a widget.
Set<String> ancestorDirsFor(String relPath) {
  final parts = relPath.split('/')..removeLast();
  final dirs = <String>{};
  final walked = <String>[];
  for (final part in parts) {
    if (part.isEmpty) continue;
    walked.add(part);
    dirs.add(walked.join('/'));
  }
  return dirs;
}

// relPath per open project and reset when the project root changes.
bool projectFileEntryIsHidden(ProjectFileEntry entry) {
  return entry.relPath
      .split('/')
      .where((segment) => segment.isNotEmpty)
      .contains(_hiddenProjectTreeDir);
}

/// The live multi-file viewer's panel list (v4.0.8, Antigravity-
/// style live editing view). Touching a file moves it to the END (most
/// recent); at most [max] distinct files stay — oldest evicted. Pure.
List<String> nextAgentPanels(
  List<String> current,
  String touched, {
  int max = 4,
}) {
  if (touched.isEmpty) return current;
  final next = [...current]..remove(touched);
  next.add(touched);
  while (next.length > max) {
    next.removeAt(0);
  }
  return next;
}

/// Rows visible given the set of collapsed directory relPaths (v4.0.4):
/// an entry hides when ANY collapsed dir is an ancestor of its relPath.
/// The collapsed dir's own row stays visible (that's what you click to
/// reopen it) — including a collapsed dir nested under another collapsed
/// dir, which hides like everything else beneath the outer fold.
List<ProjectFileEntry> collapsedTreeEntries(
  List<ProjectFileEntry> entries,
  Set<String> collapsedDirs,
) {
  if (collapsedDirs.isEmpty) return entries;
  return entries.where((entry) {
    for (final dir in collapsedDirs) {
      if (dir.isEmpty) continue;
      if (entry.relPath != dir && entry.relPath.startsWith('$dir/')) {
        return false;
      }
    }
    return true;
  }).toList();
}

List<ProjectFileEntry> visibleProjectFileEntries(
  List<ProjectFileEntry> entries,
) {
  return entries.where((entry) => !projectFileEntryIsHidden(entry)).toList();
}

int _intFromJson(dynamic value) {
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

double _doubleFromJson(dynamic value) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '') ?? 0;
}

Map<String, dynamic> _jsonMap(dynamic value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) {
    return value.map((key, item) => MapEntry(key.toString(), item));
  }
  return {};
}

String usageLimitsAgentKey(String value) {
  final normalized = value.toLowerCase();
  if (normalized.contains('codex') || normalized.contains('gpt')) {
    return 'codex';
  }
  if (normalized.contains('claude') ||
      normalized.contains('opus') ||
      normalized.contains('sonnet') ||
      normalized.contains('haiku') ||
      normalized.contains('fable')) {
    return 'claude';
  }
  if (normalized.contains('hermes')) return 'hermes';
  if (normalized.contains('gemini')) return 'gemini';
  if (normalized.contains('ollama') ||
      normalized.contains('local') ||
      normalized.contains('qwen') ||
      normalized.contains('llama') ||
      normalized.contains('mistral')) {
    return 'ollama';
  }
  return normalized.trim();
}

String usageLimitsAgentKeyForSession(CrewsSession? session) {
  if (session == null) return '';
  return usageLimitsAgentKey(
    [session.rawAgent, session.agent, session.model].join(' '),
  );
}

String usageLimitsProviderLabel(String key) {
  final normalized = usageLimitsAgentKey(key);
  return switch (normalized) {
    'codex' => 'Codex',
    'hermes' => 'Hermes',
    'gemini' => 'Gemini',
    'ollama' => 'Ollama',
    'claude' => 'Claude',
    '' => 'Usage limits',
    _ =>
      normalized
          .split(RegExp(r'[-_\s]+'))
          .where((part) => part.isNotEmpty)
          .map((part) => '${part[0].toUpperCase()}${part.substring(1)}')
          .join(' '),
  };
}

double? _optionalDouble(dynamic value) {
  if (value is num) return value.toDouble();
  return double.tryParse('$value');
}

double? _clampOptionalDouble(double? value, double min, double max) {
  if (value == null) return null;
  if (value < min) return min;
  if (value > max) return max;
  return value;
}

String _customClientSlug(String value) {
  var slug = value
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9_-]+'), '-')
      .replaceAll(RegExp(r'-{2,}'), '-')
      .replaceAll(RegExp(r'^[-_]+|[-_]+$'), '');
  if (slug.isEmpty) slug = 'custom-client';
  if (!slug.startsWith('custom-')) slug = 'custom-$slug';
  return slug;
}

/// Crews self-updating dropdowns (v3.8.5): overlays a discovery-route
/// [AgentOption] list (GET /client/models — see CrewsBridge.modelDiscovery)
/// on top of a known-good fallback list (the app's current `agentOptions`,
/// itself already `AgentOption.fallbacks` when nothing better has loaded
/// yet). Discovery entries win per key when present; any key discovery
/// didn't return keeps its fallback so an agent is never dropped, and an
/// empty/failed discovery list changes nothing — the caller never sees an
/// empty dropdown. Pure and widget-free so it's directly unit-testable.
List<AgentOption> mergeAgentOptionsWithFallback(
  List<AgentOption> discovered,
  List<AgentOption> fallback,
) {
  if (discovered.isEmpty) return fallback;
  final byKey = {for (final option in discovered) option.key: option};
  final merged = <AgentOption>[];
  final seen = <String>{};
  for (final option in fallback) {
    merged.add(byKey[option.key] ?? option);
    seen.add(option.key);
  }
  for (final option in discovered) {
    if (seen.add(option.key)) merged.add(option);
  }
  return merged;
}

List<AgentOption> launchableAgentOptions(Iterable<AgentOption> options) {
  return options.where((option) => option.connected).toList(growable: false);
}

List<MessageAttachment> messageAttachmentsFromJson(dynamic raw) {
  if (raw is! List) return const [];
  final result = <MessageAttachment>[];
  for (final entry in raw) {
    if (entry is! Map) continue;
    final path = (entry['path'] ?? '').toString();
    final name = (entry['name'] ?? '').toString();
    if (path.isEmpty && name.trim().isEmpty) continue;
    final isImage = entry['is_image'] == true || isImagePath(path);
    result.add(
      MessageAttachment(
        name: name,
        path: path,
        isImage: isImage,
        isVideo: entry['is_video'] == true,
      ),
    );
  }
  return result;
}

/// How far through a plan the work is, as a sentence a person can read.
String planProgressLabel(List<PlanStep> steps) {
  if (steps.isEmpty) return '';
  final done = steps.where((s) => s.isDone).length;
  if (done == steps.length) return 'All $done done';
  final doing = steps.where((s) => s.isDoing).toList();
  if (doing.isNotEmpty) {
    return 'Step ${done + 1} of ${steps.length}: ${doing.first.text}';
  }
  return '$done of ${steps.length} done';
}

List<String> _stringList(dynamic raw) {
  if (raw is! List) return const [];
  return raw
      .map((item) => item.toString().trim())
      .where((item) => item.isNotEmpty)
      .toList();
}

String _agentIconAsset(String raw) {
  final value = raw.toLowerCase();
  if (value.contains('qwen')) return '$_agentIconBase/qwen-color.svg';
  if (value.contains('codex')) return '$_agentIconBase/codex-color.svg';
  if (value.contains('gemini')) return '$_agentIconBase/gemini-color.svg';
  if (value.contains('hermes')) return '$_agentIconBase/hermes.svg';
  if (value.contains('gpt') || value.contains('openai')) {
    return '$_agentIconBase/openai.svg';
  }
  if (value.contains('ollama') || value.contains('local')) {
    return '$_agentIconBase/ollama.svg';
  }
  return '$_agentIconBase/claudecode-color.svg';
}

// Only the currentColor-fill SVGs (ollama, openai) need a tint — the other
// brand marks carry their own colors and must render untouched.
Color? _agentIconTint(String raw) {
  final value = raw.toLowerCase();
  if (value.contains('ollama') || value.contains('local')) return Colors.white;
  if (value.contains('hermes')) return Colors.white;
  if (value.contains('gpt') || value.contains('openai')) return Colors.white;
  return null;
}

String _agentLabel(String raw) {
  final value = raw.toLowerCase();
  if (value.contains('qwen')) return 'Qwen';
  if (value.contains('antigravity')) return 'Antigravity';
  if (value.contains('codex')) return 'Codex';
  if (value.contains('gemini')) return 'Gemini CLI';
  if (value.contains('hermes')) return 'Hermes';
  if (value.contains('gpt') || value.contains('openai')) return 'OpenAI';
  if (value.contains('ollama') || value.contains('local')) return 'Ollama';
  return 'Claude Code';
}

String _attachmentName(String path) {
  final clean = path.replaceAll('\\', '/').trim();
  if (clean.isEmpty) return 'attachment';
  final parts = clean.split('/').where((part) => part.isNotEmpty).toList();
  return parts.isEmpty ? clean : parts.last;
}

String attachmentNameForTest(String path) => _attachmentName(path);

List<CrewsSession> openSessionTabs({
  required List<String> openIds,
  required List<CrewsSession> sessions,
  required String? activeId,
}) {
  final ids = syncOpenSessionTabIds(
    openIds: openIds,
    sessions: sessions,
    activeId: activeId,
  );
  final byId = {for (final session in sessions) session.id: session};
  return ids.map((id) => byId[id]).whereType<CrewsSession>().toList();
}

/// The open tabs the top bar shows for the sidebar tab currently selected.
///
/// Project chats and loose conversations are two separate rows of tabs, not
/// one mixed row (reported: "project conversation tabs at top should be
/// separated from conversation tabs on top of the app... right now they are
/// mashed together"). Selecting Conversations on the left leaves the project
/// tabs behind; selecting Projects brings them back. Nothing is closed — the
/// hidden tabs stay in `openIds` and keep being persisted, so this is a view
/// filter and never loses a tab.
///
/// The active session is always kept, whatever scope it belongs to: a lit tab
/// the bar refuses to draw would leave the row empty above a full pane.
List<CrewsSession> tabsForSidebarScope({
  required List<CrewsSession> tabs,
  required String scope,
  String? activeId,
}) {
  final wantsProjectChats = scope == 'project';
  return tabs
      .where(
        (session) =>
            session.id == activeId || session.projectChat == wantsProjectChats,
      )
      .toList();
}

bool _sameStringList(List<String> left, List<String> right) {
  if (left.length != right.length) return false;
  for (var i = 0; i < left.length; i++) {
    if (left[i] != right[i]) return false;
  }
  return true;
}

List<String> placeSplitPairAdjacent({
  required List<String> openIds,
  required String leftId,
  required String rightId,
}) {
  if (leftId.isEmpty || rightId.isEmpty || leftId == rightId) return openIds;
  final leftIndex = openIds.indexOf(leftId);
  final rightIndex = openIds.indexOf(rightId);
  if (leftIndex < 0 || rightIndex < 0) return openIds;
  final insertIndex = leftIndex < rightIndex ? leftIndex : rightIndex;
  final result = [
    for (final id in openIds)
      if (id != leftId && id != rightId) id,
  ];
  result.insertAll(insertIndex.clamp(0, result.length).toInt(), [
    leftId,
    rightId,
  ]);
  return result;
}

List<String> reorderWorkspaceTabs({
  required List<String> openIds,
  required String sourceId,
  required String? targetId,
  required bool insertAfter,
  required bool splitEnabled,
  required String? splitLeftId,
  required String? splitRightId,
}) {
  final left = splitLeftId ?? '';
  final right = splitRightId ?? '';
  final splitPairActive =
      splitEnabled &&
      left.isNotEmpty &&
      right.isNotEmpty &&
      left != right &&
      openIds.contains(left) &&
      openIds.contains(right);
  final normalizedOpenIds = splitPairActive
      ? placeSplitPairAdjacent(openIds: openIds, leftId: left, rightId: right)
      : openIds;

  if (!normalizedOpenIds.contains(sourceId)) return normalizedOpenIds;

  List<String> groupFor(String id, List<String> ids) {
    if (splitPairActive && (id == left || id == right)) {
      return [left, right];
    }
    return [id];
  }

  final sourceGroup = groupFor(sourceId, normalizedOpenIds);
  if (targetId != null && !normalizedOpenIds.contains(targetId)) {
    return normalizedOpenIds;
  }
  final targetGroup = targetId == null
      ? const <String>[]
      : groupFor(targetId, normalizedOpenIds);
  if (targetGroup.any(sourceGroup.contains)) return normalizedOpenIds;

  final remaining = [
    for (final id in normalizedOpenIds)
      if (!sourceGroup.contains(id)) id,
  ];
  var insertIndex = remaining.length;
  if (targetId != null && targetGroup.isNotEmpty) {
    final targetIndices = [
      for (final id in targetGroup) remaining.indexOf(id),
    ].where((index) => index >= 0).toList();
    if (targetIndices.isEmpty) return openIds;
    targetIndices.sort();
    insertIndex = insertAfter ? targetIndices.last + 1 : targetIndices.first;
  }
  remaining.insertAll(
    insertIndex.clamp(0, remaining.length).toInt(),
    sourceGroup,
  );
  return remaining;
}

(String, String)? orderedSplitPairForTabs(
  List<CrewsSession> tabs,
  String firstId,
  String secondId,
) {
  if (firstId == secondId) return null;
  final firstIndex = tabs.indexWhere((session) => session.id == firstId);
  final secondIndex = tabs.indexWhere((session) => session.id == secondId);
  if (firstIndex < 0 || secondIndex < 0) return null;
  return firstIndex < secondIndex ? (firstId, secondId) : (secondId, firstId);
}

(String, String)? restoredSplitPairForWorkspaceState({
  required CrewsAppState appState,
  required List<String> openIds,
  required List<CrewsSession> sessions,
}) {
  return validSplitPairForOpenTabs(
    enabled: appState.splitViewEnabled,
    leftId: appState.splitLeftSessionId,
    rightId: appState.splitRightSessionId,
    openIds: openIds,
    sessions: sessions,
  );
}

(String, String)? validSplitPairForOpenTabs({
  required bool enabled,
  required String? leftId,
  required String? rightId,
  required List<String> openIds,
  required List<CrewsSession> sessions,
}) {
  if (!enabled) return null;
  final left = leftId ?? '';
  final right = rightId ?? '';
  if (left.isEmpty || right.isEmpty || left == right) return null;
  final open = openIds.toSet();
  if (!open.contains(left) || !open.contains(right)) return null;
  final valid = sessions
      .map((session) => session.id)
      .where((id) => id.isNotEmpty)
      .toSet();
  if (!valid.contains(left) || !valid.contains(right)) return null;
  return (left, right);
}

List<String> workspaceTabSessionIds(
  List<CrewsWorkspaceTab> tabs,
  List<CrewsSession> sessions,
) {
  final valid = sessions
      .map((session) => session.id)
      .where((id) => id.isNotEmpty)
      .toSet();
  final result = <String>[];
  for (final tab in tabs) {
    final id = tab.sessionId;
    if (!valid.contains(id) || result.contains(id)) continue;
    result.add(id);
  }
  return result;
}

List<CrewsSession> sessionsForScope(List<CrewsSession> sessions, String scope) {
  return sessions.where((session) {
    // v4.0.3: Conversations = loose/terminal chats ONLY. Project
    // chats are findable solely under their project's drop-down in the
    // Projects tab — listing them here auto-opened a project mid-browse
    // ("confusing and disorganized"). Workers stay hidden too.
    if (session.isWorker) return false;
    if (session.projectChat) return false;
    return true;
  }).toList();
}

/// The sessions-filter tab (Conversations/Projects) to start on, from the
/// persisted `session_scope` display preference — defaults to 'primary'
/// ("Conversations") when nothing valid was ever saved, and coerces the
/// retired 'terminal'/'all' scopes (pre-v3.9.1) there too.
/// The client filter to start on (v4.0.4): the persisted pick, else claude
/// — never 'all' (reported: the list "always opens in all mode"). 'all' is
/// still reachable by tapping the active chip off, and persists like any
/// other pick once chosen deliberately.
String agentFilterFromPreferences(Map<String, dynamic> preferences) {
  final stored = (preferences['agent_filter'] ?? '').toString();
  if (stored == 'all') return 'all';
  return stored.isNotEmpty ? stored : 'claude';
}

String sessionScopeFromPreferences(Map<String, dynamic> preferences) {
  final stored = (preferences['session_scope'] ?? '').toString();
  return _knownSessionScopes.contains(stored) ? stored : 'primary';
}

/// Which side the project chat pane opens on, remembered across restarts.
///
/// Reported 2026-09-10: "currently it defaults to chat on left, but I
/// always end up switching it back to right." Same shape as
/// [sessionScopeFromPreferences] — one saved choice, not per-project,
/// because he switches it back the same way every time regardless of which
/// project he's in.
String projectChatSideFromPreferences(Map<String, dynamic> preferences) {
  final stored = (preferences['project_chat_side'] ?? '').toString();
  return stored == 'left' ? 'left' : 'right';
}

/// How Relay Mode's send-to-other-agent button behaves: 'confirm' drops the
/// message into the other chat's box for one more Enter, 'auto' fires it
/// immediately. Asked for 2026-09-10, as a standing setting rather than a
/// per-turn choice — "this option shouldn't appear on every turn, it should
/// be in the relay options section... in settings." Defaults to 'confirm':
/// two agents relaying with no human pause between them can loop with
/// nobody watching, the same failure shape as this project's own turn-cap
/// and stall-watchdog bugs, just doubled.
String relaySendModeFromPreferences(Map<String, dynamic> preferences) {
  final stored = (preferences['relay_send_mode'] ?? '').toString();
  return stored == 'auto' ? 'auto' : 'confirm';
}

/// Architect's share of the width in side-by-side Relay layout, as a
/// fraction (Builder gets the rest). Reported 2026-09-11: "whenever it
/// opens its opens with both chats compressed... let it open with however
/// the user closed it last." No divider was draggable at all before this --
/// both sides were locked to an even split. Clamped so neither side can be
/// dragged down to nothing; an invalid or missing value falls back to 0.5,
/// "fully open" on both sides being the only sane default when there is
/// nothing saved yet.
double relaySplitFractionFromPreferences(Map<String, dynamic> preferences) {
  final stored = preferences['relay_split_fraction'];
  final value = stored is num ? stored.toDouble() : 0.5;
  if (value.isNaN || value.isInfinite) return 0.5;
  return value.clamp(0.32, 0.68);
}

/// Reported 2026-09-11: "we could also fit them side by side and keep all
/// the same exact features as the regular chat from projects... two
/// modes. the one we just built horizontally [the stacked layout], which
/// should continue to look the way we built it, but then a vertical mode
/// where the chat boxes sit side by side with all the same feature
/// locations as the original project chats." 'stacked' (the default,
/// unchanged) is Architect over Builder, its own compact layout;
/// 'sideBySide' is two full, ordinary-looking project chat columns next
/// to each other.
String relayLayoutFromPreferences(Map<String, dynamic> preferences) {
  final stored = (preferences['relay_layout'] ?? '').toString();
  return stored == 'sideBySide' ? 'sideBySide' : 'stacked';
}

/// Reported 2026-09-11: "when in vertical mode, the arrow that appears in
/// the chat bubble indicating it will send to architect or builder must
/// always face the one its sending to, even if it gets swapped left to
/// right, or top to bottom." The forward FAB's direction can no longer be
/// a fixed per-role constant now that layout AND swap both move where the
/// partner actually is -- this works it out from where each role is
/// actually rendered.
IconData relayForwardIcon({
  required String layout,
  required bool swapped,
  required String fromRole,
}) {
  final architectIsFirst = !swapped;
  final fromIsArchitect = fromRole == 'architect';
  if (layout == 'sideBySide') {
    final fromIsLeft = fromIsArchitect ? architectIsFirst : !architectIsFirst;
    return fromIsLeft ? Icons.arrow_forward : Icons.arrow_back;
  }
  final fromIsTop = fromIsArchitect ? architectIsFirst : !architectIsFirst;
  return fromIsTop ? Icons.arrow_downward : Icons.arrow_upward;
}

List<CrewsProject> filterCrewsProjects(List<CrewsProject> projects, String query) {
  final cleanQuery = query.trim().toLowerCase();
  if (cleanQuery.isEmpty) return [...projects];
  return projects.where((project) {
    return project.label.toLowerCase().contains(cleanQuery) ||
        project.root.toLowerCase().contains(cleanQuery);
  }).toList();
}

String projectChatRootForSession(CrewsSession? session) {
  if (session == null || session.isWorker) return '';
  final project = _normalizedProjectPath(session.projectRoot);
  if (project.isNotEmpty && !_isFreeChatRoot(project)) return project;
  final cwd = _normalizedProjectPath(session.cwd);
  if (cwd.isNotEmpty && !_isFreeChatRoot(cwd)) return cwd;
  return '';
}

/// Which sidebar tab the app must open on, given what was saved and which
/// chat is being restored.
///
/// A project chat belongs to its project and nowhere else. Reopening Crews put
/// one in Conversations: "it should have never been kicked over to
/// conversations. conversations is strictly for conversations only."
///
/// The saved scope had been wiped by an unrelated Save in Options, so it fell
/// back to 'primary' and the restored chat came with it. Even with that fixed,
/// a preference is a preference: the chat being restored is the fact. If it
/// belongs to a project, the answer is 'project' whatever was stored.
String bootSessionScope({
  required String storedScope,
  required CrewsSession? restoredSession,
  required String bootProjectRoot,
}) {
  if (projectChatRootForSession(restoredSession).isNotEmpty) return 'project';
  if (storedScope.isNotEmpty) return storedScope;
  return bootProjectRoot.isNotEmpty ? 'project' : 'primary';
}

/// A streaming reply split into what it said EARLIER and what it is saying now.
///
/// The bridge separates each thing the agent says with a blank line, so a turn
/// that talks nine times arrives as one message with nine paragraphs in it. A
/// finished turn already folds those away behind "said N things while
/// working"; a RUNNING one pasted every one of them into the transcript, which
/// on a seventeen-minute turn is the wall of text the fold exists to prevent.
///
/// Reported with nine of them on screen: "it's not concise and its jargony
/// plus theres no headers".
///
/// Nothing is dropped. The earlier ones move behind the same fold they would
/// end up behind anyway; the newest stays visible, because that is the one
/// that says what is happening now.
({List<String> earlier, String current}) liveNarration(String content) {
  final parts = content
      .split(RegExp(r'\n\s*\n'))
      .map((part) => part.trim())
      .where((part) => part.isNotEmpty)
      .toList();
  if (parts.length <= 1) {
    return (earlier: const <String>[], current: content.trim());
  }
  return (earlier: parts.sublist(0, parts.length - 1), current: parts.last);
}

/// A reply split at its ANSWER: everything before the last `Complete:` folds.
///
/// The agent is told a progress note is one line and never uses the blocks. It
/// does it anyway: one 5,257-character message arrived carrying SIX complete
/// Complete/Found/Next/You answers, and every one of them was drawn into the
/// transcript. Reported: "this wall of text is three times longer than i can
/// screen shot WHAT THE FUCK???"
///
/// Asking harder has been tried three times in a day. This does not ask.
///
/// The rule is simply: the ANSWER is what starts at the last `Complete:`.
/// Everything before it — twenty-five progress notes, five earlier answers,
/// any mixture — is narration, and folds behind "said N things while working".
/// Reachable, not deleted, not in the way.
///
/// Reported after a turn that wrote twenty-five notes and then its answer:
/// "so whats the fix? cause this is getting old."
///
/// A normal reply is untouched: it BEGINS with `Complete:`, so there is
/// nothing before it to fold. A reply with no blocks at all is untouched too.
({List<String> earlier, String current}) foldRepeatedAnswers(String content) {
  final marker = RegExp(r'(^|\n)\s*(\*\*)?Complete:', caseSensitive: false);
  final hits = marker.allMatches(content).toList();
  if (hits.isEmpty) {
    return (earlier: const <String>[], current: content);
  }
  final last = hits.last;
  final cut = last.start == 0 ? 0 : last.start + 1;
  final before = content.substring(0, cut).trim();
  final answer = content.substring(cut).trim();
  if (before.isEmpty) return (earlier: const <String>[], current: content);
  final earlier = before
      .split(RegExp(r'\n\s*\n'))
      .map((part) => part.trim())
      .where((part) => part.isNotEmpty)
      .toList();
  return (earlier: earlier, current: answer);
}

/// Reported 2026-09-10, from a screenshot of the Acquire Hand Off picker
/// listing "Fedora Auto Clicker — Builder" four times over: "why every one
/// of these say architect and builder are those all different chats? whats
/// going on here? this is sloppy." They were genuinely different chats --
/// Relay's own new-chat title was a fixed literal (`'$project — $role'`)
/// with no uniqueness check, so pairing the same project twice in one
/// night, both times starting fresh chats, produced two chats sharing one
/// name with nothing to tell them apart. Numbers the same way a repeated
/// Handoff title already does elsewhere in this file.
String nextFreeSessionTitle(String base, Iterable<String> existingTitles) {
  final taken = existingTitles.toSet();
  if (!taken.contains(base)) return base;
  var suffix = 2;
  while (taken.contains('$base $suffix')) {
    suffix++;
  }
  return '$base $suffix';
}

String projectChatLabelForRoot(String root) {
  final clean = _normalizedProjectPath(root);
  if (clean.isEmpty) return 'Project';
  final parts = clean.split('/').where((part) => part.isNotEmpty).toList();
  return parts.isEmpty ? clean : parts.last;
}

String _normalizedProjectPath(String path) {
  var clean = path.trim();
  if (clean == '~') {
    final home = userHomeDirectory();
    if (home.isNotEmpty) clean = home;
  }
  clean = clean.replaceAll(RegExp(r'/+$'), '');
  return clean.isEmpty ? '' : clean;
}

bool _isFreeChatRoot(String root) {
  final clean = _normalizedProjectPath(root);
  final home = _normalizedProjectPath(userHomeDirectory());
  return clean.isEmpty || clean == '/' || clean == '~' || clean == home;
}

List<CrewsSession> sessionsForProjectRoot(
  List<CrewsSession> sessions,
  String root,
) {
  final selected = _normalizedProjectPath(root);
  if (selected.isEmpty) return const [];
  return sessions.where((session) {
    if (session.isWorker) return false;
    return pathsRelated(selected, projectChatRootForSession(session));
  }).toList();
}

List<CrewsSession> sessionsForProject(
  List<CrewsSession> sessions,
  CrewsSession? active,
) {
  return sessionsForProjectRoot(sessions, projectChatRootForSession(active));
}

/// The Architect/Builder pair currently paired for one project, or null if
/// this project has no active Relay pairing. Reported 2026-09-10: Relay
/// Mode's stacked layout must live INSIDE the project section itself
/// ("This should look EXACTLY like the original project section but with
/// two chats stacked instead of one stack solo") rather than through the
/// generic split-view feature, so it needs its own way to find the pair
/// for whichever project is currently open -- independent of which tab
/// happens to be active, or of _splitViewEnabled entirely.
(CrewsSession, CrewsSession)? relayPairForProjectRoot(
  List<CrewsSession> sessions,
  String projectRoot,
) {
  if (projectRoot.isEmpty) return null;
  // Reported 2026-09-10: after repeated Relay testing left several old
  // pairs on one project, "Acquire Hand Off" deployed correctly to the
  // newest pair (confirmed on the bridge) but the stacked view showed
  // "No messages loaded" for both roles. Root cause: the old loop below
  // scanned every architect/builder for this project and let each later
  // match silently OVERWRITE the one before it, with no break -- so it
  // returned whichever pair happened to be LAST in `sessions`, not the
  // newest one, whenever more than one pair existed. Sorting newest-first
  // and returning the first complete, cross-referenced pair fixes it.
  final candidates = sortCrewsSessions(
    sessionsForProjectRoot(sessions, projectRoot),
    SessionSortMode.newest,
  );
  final byId = {for (final session in candidates) session.id: session};
  for (final session in candidates) {
    if (session.relayRole != 'architect') continue;
    final partner = byId[session.relayPartnerSessionId];
    if (partner != null &&
        partner.relayRole == 'builder' &&
        partner.relayPartnerSessionId == session.id) {
      return (session, partner);
    }
  }
  return null;
}

/// Reported 2026-09-10, once Relay Mode actually opened: "instead of having
/// TWO tabs there's no point because i see both chats in the same project."
/// True -- once paired, the stacked project view shows both chats regardless
/// of which tab is "active", so two full separate tabs to click between are
/// dead weight. The tab bar uses this to find a session's paired partner
/// AMONG THE TABS CURRENTLY OPEN (not just paired on disk) so it can merge
/// them into one combined tile instead -- if the partner isn't open as its
/// own tab, there's nothing to merge and the session renders as a normal,
/// single tab.
CrewsSession? relayPartnerAmongOpenTabs(
  List<CrewsSession> openTabs,
  CrewsSession session,
) {
  if (session.relayRole.isEmpty || session.relayPartnerSessionId.isEmpty) {
    return null;
  }
  for (final other in openTabs) {
    if (other.id == session.relayPartnerSessionId &&
        other.relayPartnerSessionId == session.id) {
      return other;
    }
  }
  return null;
}

/// Reported 2026-09-10, after repeated Relay testing left a project with
/// 12 leftover relay-created chats: "I have all these different chats
/// popping up when pressing acquire hand off... this is a huge waste of
/// resources and bloat in the app and confuses me. We need to eliminate
/// all of those that weren't created by relay and hone in on which chat I
/// need to get a hand off from." A relay-created chat is plumbing, not a
/// real conversation worth pulling a summary from -- it never belongs in
/// the Acquire Hand Off picker, however many of them pile up.
List<CrewsSession> handoffSourceCandidates(List<CrewsSession> candidates) {
  return candidates.where((session) => session.relayRole.isEmpty).toList();
}

bool pathsRelated(String left, String right) {
  final a = _normalizedProjectPath(left);
  final b = _normalizedProjectPath(right);
  if (a.isEmpty || b.isEmpty) return false;
  if (a == b) return true;
  return a.startsWith('$b/') || b.startsWith('$a/');
}

bool sessionBelongsToProject(CrewsSession? session, String projectRoot) {
  if (session == null || session.isWorker) return false;
  final selected = _normalizedProjectPath(projectRoot);
  final sessionRoot = projectChatRootForSession(session);
  return selected.isNotEmpty && selected == sessionRoot;
}

CrewsSession? activeProjectChatForRoot(
  CrewsSession? session,
  String projectRoot,
) {
  if (session == null || !session.projectChat) return null;
  return sessionBelongsToProject(session, projectRoot) ? session : null;
}

// ---- Project-chat scoping (product decision) ----------------------
// A project's conversations live inside its tab, never as loose top-level
// tabs — see the `syncOpenSessionTabIds`/`openSessionTabIds` guards above for
// the tab-composition side. These helpers cover the other two pieces: the
// right-panel chat list for an open project, and the project-level busy
// light (extends v3.8.0's per-session `busyTabIds` to project granularity).

/// Every explicit project chat (`project_chat: true`) whose own project root
/// matches `root` — the list shown in a project tab's right panel, newest
/// first.
List<CrewsSession> projectChatSessionsForRoot(
  List<CrewsSession> sessions,
  String root,
) {
  final selected = _normalizedProjectPath(root);
  if (selected.isEmpty) return const [];
  final matches = sessions.where((session) {
    if (!session.projectChat) return false;
    return _normalizedProjectPath(projectChatRootForSession(session)) ==
        selected;
  }).toList();
  return sortCrewsSessions(matches, SessionSortMode.newest);
}

/// Whether switching chats should rebuild the project file pane.
///
/// Only when the project actually changed. Reloading the same project's files
/// empties the tree and refills it, which reads as the whole project pane
/// flinching every time you change chat (reported: "the entire project skips
/// when i click a new client... it should never make the project box skip").
bool shouldReloadProjectFiles({
  required String rootBefore,
  required String rootAfter,
}) {
  if (rootAfter.isEmpty) return false;
  return rootBefore != rootAfter;
}

/// The project's newest chat with `agentKey`, or null if it has none.
///
/// Tapping a client under the message box should land on THAT client's chat
/// for this project, not start another one every time (requested: "if you
/// switched clients it would just swap the chat to the next clients chat
/// box"). Only when the project has no chat with that client is a new one
/// worth creating.
///
/// Newest first, so a project with three Codex chats lands on the one you were
/// last in rather than something from a fortnight ago.
CrewsSession? projectChatForAgent(
  List<CrewsSession> sessions,
  String root,
  String agentKey,
) {
  if (agentKey.trim().isEmpty) return null;
  for (final session in projectChatSessionsForRoot(sessions, root)) {
    if (sameAgent(session.rawAgent, agentKey)) return session;
  }
  return null;
}

/// The project chat to auto-focus when a project is opened from the sidebar
/// (v3.9.3): the NEWEST of the project's chats, unless the active session
/// already is one of them (never yank focus off the chat the user is in),
/// or the project has no chats yet (the placeholder + New button handles
/// that). Pure so it's unit-testable.
/// The centre pane that may be shown for a given sidebar scope.
///
/// The sidebar tab and the centre view are separate pieces of state set from
/// separate places, and they drifted: `initState` paints optimistically from a
/// local boot file, while `_loadInitial` sets the scope from the bridge's saved
/// preference moments later. When those two disagreed the scope updated and the
/// pane did not, leaving the Conversations tab selected with a project on
/// screen (reported: "makes the app look buggy").
///
/// Only the Projects scope may show the project pane. Anything else showing it
/// is a mismatch, and is corrected to the conversation view.
/// Whether the Art view should be offered for this project at all.
///
/// A button that opens an empty view is clutter on every project that is pure
/// code (requested: "it ONLY appears if there are... if there are no images it
/// does not appear").
///
/// One exception: a view the user is ALREADY IN never disappears from under
/// them. If the tree is filtered to Art and the last picture is deleted, the
/// button must stay so there is a way back out.
bool showArtView({required bool hasImages, required ProjectFileViewMode mode}) {
  return hasImages || mode == ProjectFileViewMode.images;
}

/// The compact composer action appears only when the meter is genuinely full.
/// Rounding 99.6% to the displayed 100 must not turn the bar red or expose a
/// premature handoff action.
bool showContextHandoffButton(
  CrewsSession? session, {
  required bool onHandoffAvailable,
}) {
  return onHandoffAvailable && session?.contextIsFull == true;
}

/// Which running chats should block an immediate app exit.
///
/// A successful live bridge response replaces the cached bridge list. If the
/// close-time request fails, the last confirmed list remains the safe fallback.
/// Work started by this window is always included.
Set<String> exitBusySessionIds({
  required Iterable<String> localSessionIds,
  required Iterable<String> lastKnownBridgeSessionIds,
  Iterable<String>? liveBridgeSessionIds,
}) {
  return {
    ...localSessionIds.where((id) => id.trim().isNotEmpty),
    ...(liveBridgeSessionIds ?? lastKnownBridgeSessionIds).where(
      (id) => id.trim().isNotEmpty,
    ),
  };
}

/// How much of the composer divider represents used context.
///
/// The old context meter occupied its own row. The existing one-pixel divider
/// now carries the same information without taking any additional space.
double contextLimitFillFraction(num percent) {
  return (percent / 100).clamp(0.0, 1.0).toDouble();
}

/// The status line for a finished test/build run.
///
/// A run's real output is hundreds of lines; the status bar has room for one.
/// Pass or fail first, because that is the whole question, then the counts the
/// runner itself printed.
String projectTaskSummaryLine(String task, Map<String, dynamic> result) {
  final error = (result['error'] ?? '').toString();
  if (error.isNotEmpty) return 'Could not run $task: $error';
  final passed = result['passed'] == true;
  final summary = result['summary'];
  final counts = summary is List
      ? summary
            .map((line) => line.toString().trim())
            .where((line) => RegExp(r'\d').hasMatch(line) && line.length < 70)
            .toList()
      : const <String>[];
  final detail = counts.isNotEmpty ? counts.last : '';
  final verdict = passed ? '$task passed' : '$task FAILED';
  return detail.isEmpty ? verdict : '$verdict - $detail';
}

/// One line telling the agent what the user is actually looking at.
///
/// Without it, "see the folder icon in the viewer? it needs to be altered"
/// means nothing to the agent — it cannot see the window (requested: "I want
/// it to be self aware. if I have a specific tab open in project manager. I
/// want it to know which tab is open").
///
/// Deliberately one short line, and empty when nothing is open: it rides on
/// every message, so it has to earn its place. Only what is genuinely on
/// screen goes in.
String openViewContextLine({
  required String projectName,
  required String projectRoot,
  required String openFilePath,
  required ProjectFileViewMode fileView,
  required bool showingWorkLog,
}) {
  if (projectRoot.trim().isEmpty) return '';
  final parts = <String>[
    'Project open in Crews: ${projectName.trim().isEmpty ? projectRoot : projectName} ($projectRoot)',
  ];
  if (openFilePath.trim().isNotEmpty) {
    final rel = openFilePath.startsWith('$projectRoot/')
        ? openFilePath.substring(projectRoot.length + 1)
        : openFilePath;
    parts.add('Open in the viewer right now: $rel');
  }
  parts.add('File list showing: ${fileView.name}');
  if (showingWorkLog) {
    parts.add('The user is looking at the work log, not the chat.');
  }
  return 'What the user can see (do not mention this note):\n- ${parts.join('\n- ')}';
}

/// A tool's name said in plain words.
///
/// The steps read "Bash", "Bash icon_head.png", "Read cmp_dark.png" — tool
/// names lifted straight out of the client (reported: "I'm glad it's doing it
/// but no one knows what this means"). A name is only useful to someone who
/// already knows the tool; a sentence is useful to everyone.
///
/// Returns null for anything not recognised, so an unknown tool shows its own
/// name rather than a wrong guess.
String? plainToolName(String tool) {
  final name = tool.trim();
  // An MCP tool arrives as `mcp__<server>__<tool>`, which is the wiring
  // showing through (reported: "mcp__crews-batch__strip_halo" on screen).
  // Crews's own batch tools get a sentence; anything else at least loses the
  // prefix and the underscores.
  if (name.startsWith('mcp__')) {
    final bits = name.split('__');
    final leaf = bits.isNotEmpty ? bits.last : name;
    switch (leaf) {
      case 'strip_halo':
        return 'Cleaned the shadow off images';
      case 'batch_resize':
        return 'Resized images';
      case 'image_info':
        return 'Checked image sizes';
      case 'find_files':
        return 'Listed files';
      case 'find_in_files':
        return 'Searched the files';
      case 'batch_replace':
        return 'Changed text across files';
      case 'batch_rename':
        return 'Renamed files';
      case 'run_task':
        return "Ran the project's tests";
      case 'project_health':
        return 'Checked the project';
      default:
        return leaf.replaceAll('_', ' ');
    }
  }
  switch (name) {
    case 'Bash':
    case 'shell':
      return 'Ran a command';
    case 'Read':
    case 'ReadFile':
      return 'Read';
    case 'Edit':
    case 'MultiEdit':
      return 'Changed';
    case 'Write':
    case 'WriteFile':
      return 'Wrote';
    case 'NotebookEdit':
      return 'Changed a notebook';
    case 'Grep':
      return 'Searched the files';
    case 'Glob':
      return 'Looked for files';
    case 'Task':
    case 'Agent':
      return 'Handed work to a helper';
    case 'WebFetch':
      return 'Fetched a page';
    case 'WebSearch':
      return 'Searched the web';
    case 'TodoWrite':
      return 'Updated its plan';
    case 'ListDir':
    case 'LS':
      return 'Listed a folder';
    default:
      return null;
  }
}

/// Why a file panel will never show anything, or '' when it is genuinely still
/// loading.
///
/// The panel treated "no content" as "not arrived yet" and sat on "Loading…"
/// for ever. Two of the things it was waiting on could never arrive: a path on
/// the Windows build machine, which does not exist on this computer, and a
/// fragment of Rust type text that was never a file name at all. Reported:
/// "whats this? lading queue? ... inestigate the hang on loading".
///
/// Judged from the text alone, so it costs nothing and can be tested without
/// touching a disk.
String previewUnavailableReason(String path) {
  final value = path.trim();
  if (value.isEmpty) return 'No file chosen';

  // C:\... or \\server\share — a real path, just not on this machine.
  final windowsDrive = RegExp(r'^[A-Za-z]:[\\/]').hasMatch(value);
  if (windowsDrive || value.startsWith(r'\\')) {
    return 'That file is on the Windows machine, not this one';
  }

  // Code fragments arrive here when something mistakes a type or an expression
  // for a file name: "Result<CapturedFrame," is not a path and never will be.
  if (value.contains('<') || value.contains('>') || value.contains(',')) {
    return 'Not a file name';
  }

  // Anything with no separator at all and no dot is not a path either.
  if (!value.contains('/') && !value.contains('.')) return 'Not a file name';

  return '';
}

/// One readable line for a step: what it did, in plain words, and to what.
///
/// "Bash icon_head.png" becomes "Ran a command on icon_head.png"; "Read
/// cmp_dark.png" stays "Read cmp_dark.png", which already read fine.
String plainStepLine(String action, String fileName) {
  final plain = plainToolName(action);
  if (plain == null) return fileName.isEmpty ? action : '$action $fileName';
  if (fileName.isEmpty) return plain;
  // "Ran a command" needs a joining word; "Read"/"Wrote"/"Changed" do not.
  return plain.contains(' ') && !plain.endsWith('a helper')
      ? '$plain on $fileName'
      : '$plain $fileName';
}

/// The command inside a step, without the shell that carried it.
///
/// Codex runs everything through a login shell, so every step read
/// `$ /bin/bash -lc "sed -n '1,240p' FILE && printf '\\n---\\n'"` — the
/// wrapper, the quoting and the escapes all on screen, and the actual command
/// buried (reported: "showing me nonsense instead of meaningful
/// conversation"). This unwraps it back to what was really run.
///
/// Only the first line survives: a heredoc or a five-line script is a wall in
/// a one-line step, and the first line says what it is.
String readableCommand(String raw) {
  var text = raw.trim();
  final hadPrompt = text.startsWith(r'$');
  if (hadPrompt) text = text.substring(1).trimLeft();
  final wrapper = RegExp(
    r'^(?:/usr/bin/|/bin/)?(?:ba|z)?sh\s+-[a-zA-Z]*c\s+(.*)$',
    dotAll: true,
  );
  final match = wrapper.firstMatch(text);
  // Not a shell command — a note, a tool name. Hand it back untouched and let
  // the caller flatten it; taking "first line only" from those threw away
  // wording that read fine on one line.
  if (match == null) return raw.trim();
  {
    var inner = match.group(1)!.trim();
    // The shell's own quoting around the whole command, and the escapes that
    // quoting forced on everything inside it.
    if (inner.length > 1 &&
        ((inner.startsWith('"') && inner.endsWith('"')) ||
            (inner.startsWith("'") && inner.endsWith("'")))) {
      inner = inner.substring(1, inner.length - 1);
    }
    inner = inner
        .replaceAll(r'\"', '"')
        .replaceAll(r"\'", "'")
        .replaceAll(r'\n', '\n')
        .replaceAll(r'\$', r'$');
    text = inner.trim();
  }
  final lines = text.split(RegExp(r'\r?\n')).where((l) => l.trim().isNotEmpty);
  if (lines.isEmpty) return hadPrompt ? r'$' : '';
  final first = lines.first.trim();
  final more = lines.length > 1 ? ' \u2026' : '';
  return hadPrompt ? '\$ $first$more' : '$first$more';
}

/// The data format to hand a dragged file over in, or null for "path only".
///
/// A file manager is happy with a URI — it copies the file itself. A web page
/// is not: an upload box reads the DROPPED BYTES, so a drag carrying only a
/// path arrives as nothing (reported: "it drags but not to meshy.ai"). This
/// picks the format the bytes should be announced as, which is what lets a
/// browser recognise the drop as a file at all.
SimpleFileFormat? dragFormatForPath(String path) {
  final lower = path.toLowerCase();
  if (lower.endsWith('.png')) return Formats.png;
  if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return Formats.jpeg;
  if (lower.endsWith('.gif')) return Formats.gif;
  if (lower.endsWith('.webp')) return Formats.webp;
  if (lower.endsWith('.bmp')) return Formats.bmp;
  if (lower.endsWith('.svg')) return Formats.svg;
  return null;
}

/// Whether a path is a picture Crews can draw.
///
/// The live file panels decide what to show from the preview TEXT, and an
/// image has none — the bridge sends empty content for anything that is not
/// text. So an image panel sat on "Loading…" forever, which is exactly what
/// the Art view showed for three finished ship PNGs. Matches the bridge's own
/// list so the two cannot drift.
bool isImagePath(String path) {
  final lower = path.toLowerCase();
  for (final suffix in const [
    '.avif',
    '.bmp',
    '.gif',
    '.jpeg',
    '.jpg',
    '.png',
    '.svg',
    '.webp',
  ]) {
    if (lower.endsWith(suffix)) return true;
  }
  return false;
}

/// Yes and No, under a running reply that asked a yes/no question.
///
/// Clicking one sends that word INTO the turn that is already running, so it
/// reaches the model instead of queueing behind the very turn that asked
/// (requested: "a yes or no button to pop up when that happens... right in the
/// chat... that way it doesnt interfere with the queue but sends the yes to it
/// directly"). Once answered the row collapses to what was sent, so a second
/// click cannot fire a contradicting answer into the same question.
/// Whether a finished turn swallowed the prompt and should be sent again once.
///
/// A resumed Claude can spend an entire turn on a leftover background-task
/// notification and end it without answering what was actually asked — the
/// real case: a `gh run watch` was killed by a bridge restart, and the very
/// next turn consumed "no completion record was found for this background
/// shell command" and stopped, so the message typed that minute was never
/// answered. In a terminal that message would still be sitting there to
/// answer; Crews must not be worse than the terminal ("crews needs the same
/// quality as terminal").
///
/// Deliberately once, and only for a turn that ENDED CLEANLY with nothing
/// written. A stop, an error, or any reply at all is left alone — re-sending
/// after a real answer would double the work and the bill.
/// What to do about a turn that finished without writing a reply.
///
/// Three answers, not two. Sending it again the moment it happens is right and
/// helpful: the message was swallowed and he would otherwise have to notice and
/// retype it. Sending it again DAYS later is not — that is a question he has
/// stopped asking, arriving on its own with no explanation.
///
/// - `resend` — fresh, nothing else waiting: send it once more, quietly.
/// - `ask`    — stale, or something newer is waiting: show him the old message
///              and let him decide. His design: "come up with an alert on that
///              conversation that shows the old questions and asks if we still
///              want to send it".
/// - `ignore` — nothing to do.
///
/// The middle case exists because both alternatives were wrong. Firing it blind
/// put a days-old "are you frozen?" ahead of the request he had just written,
/// and the request never reached the agent. Dropping it silently would lose a
/// message he never got an answer to, which is how this started.
String emptyReplyAction({
  required String status,
  required String replyText,
  required String prompt,
  required bool alreadyResent,
  required bool stopRequested,
  int queuedPromptCount = 0,
  Duration? turnAge,
}) {
  if (alreadyResent || stopRequested) return 'ignore';
  if (prompt.trim().isEmpty) return 'ignore';
  if (replyText.trim().isNotEmpty) return 'ignore';
  const cleanlyFinished = {'completed', 'done', 'ok', 'success'};
  if (!cleanlyFinished.contains(status.trim().toLowerCase())) return 'ignore';

  // Something newer is waiting, so his attention has moved. Never push the old
  // one in front of it; ask instead.
  if (queuedPromptCount > 0) return 'ask';

  // Past a few minutes he is no longer sitting there waiting on it.
  if (turnAge != null && turnAge > const Duration(minutes: 3)) return 'ask';

  return 'resend';
}

/// Kept for the tests and callers that only care whether it goes straight back.
bool shouldAutoResendEmptyReply({
  required String status,
  required String replyText,
  required String prompt,
  required bool alreadyResent,
  required bool stopRequested,
  int queuedPromptCount = 0,
  Duration? turnAge,
}) =>
    emptyReplyAction(
      status: status,
      replyText: replyText,
      prompt: prompt,
      alreadyResent: alreadyResent,
      stopRequested: stopRequested,
      queuedPromptCount: queuedPromptCount,
      turnAge: turnAge,
    ) ==
    'resend';

/// The question a reply is waiting on, or '' if it is not waiting on one.
///
/// Chains an async save onto whatever is already pending for [key] in
/// [chain], so calls for the same key reach their destination in the order
/// they were MADE — never the order the network happens to deliver them.
///
/// Reported 2026-09-09: pressing "Interrupt and send" on a queued message
/// left it still showing in the queue even though it had sent. The button
/// commits the dialog's edits (still the full, pre-send list) and then,
/// moments later, drains the top item — two unawaited saves to the same
/// session's queue, fired seconds apart with nothing to guarantee the first
/// one lands at the server before the second. A slower first request
/// arriving after a faster second one left the server holding the full
/// list, and the very item that had just been sent read "queued" again the
/// next time anything reloaded it. Chaining removes the race outright: the
/// second save's own network call is not even started until the first one's
/// `Future` has completed, so arrival order can never invert.
Future<void> chainedSave(
  Map<String, Future<void>> chain,
  String key,
  Future<void> Function() save,
) {
  final previous = chain[key] ?? Future<void>.value();
  final next = previous.then((_) => save());
  chain[key] = next;
  return next;
}

/// Whether the background-jobs bar has anything new to show, so its 2s poll
/// can skip a rebuild when nothing changed.
///
/// Reported 2026-09-09 with a screenshot: a job read "still running - 16h
/// 50m" a full five hours after the bridge had corrected it to "ended", and
/// the bar never moved even though the poll behind it runs every two
/// seconds. This was why: the old check compared only `id`. A job's id
/// never changes when its STATUS does -- running to completed is the
/// ordinary, constant case -- so the exact transition this bar exists to
/// show (an ended job stays in the list on purpose, specifically so it
/// never reads as having simply vanished) was the one change this check was
/// blind to. `setState` never fired, and the stale copy from the very first
/// poll that ever saw the job just sat there.
bool sameBackgroundJobs(
  Map<String, List<BackgroundJob>> a,
  Map<String, List<BackgroundJob>> b,
) {
  if (a.length != b.length) return false;
  for (final entry in a.entries) {
    final other = b[entry.key];
    if (other == null || other.length != entry.value.length) return false;
    for (var i = 0; i < other.length; i++) {
      if (!sameBackgroundJob(other[i], entry.value[i])) return false;
    }
  }
  return true;
}

bool sameBackgroundJob(BackgroundJob a, BackgroundJob b) {
  return a.id == b.id &&
      a.title == b.title &&
      a.note == b.note &&
      a.ended == b.ended &&
      a.verified == b.verified &&
      a.canRerun == b.canRerun &&
      a.hasLog == b.hasLog &&
      a.expectedSeconds == b.expectedSeconds;
}

/// The project pane's row order for [chatSide]: `body` is always
/// `[tree, seam, viewer]`, in that fixed order.
///
/// Reported 2026-09-10: "when switching chat to left have it move project
/// tree to the right. basically swap them." Moving only `chat` left the
/// order INSIDE `body` untouched every time, so flipping chat to the left
/// just squeezed it between the tree and the viewer instead of trading
/// places with the tree — the tree never actually reached the other side.
/// Mirroring `body` too, when chat sits on the left, puts the tree on the
/// true opposite end from chat, with the viewer staying in the middle
/// either way.
List<T> projectPaneOrder<T>(String chatSide, T chat, T seam, List<T> body) {
  return chatSide == 'left'
      ? [chat, seam, ...body.reversed]
      : [...body, seam, chat];
}

/// Which OTHER open tabs [source] can split with.
///
/// Reported 2026-09-10: "why would I pair a project chat with a
/// conversation chat? when the goal is to use one agent as an architect and
/// the other as a builder for a project" — right, and the old rule did not
/// answer that: it gated Split on which SIDEBAR TAB a chat happened to be
/// sitting in (Conversations vs Projects), which is where you're currently
/// looking, not which project a chat is actually working on. A chat can
/// have its folder set to a project while sitting in Conversations, not
/// Projects — that chat and codeop's own project chat both work on codeop,
/// but the old rule kept them apart because they were shown in different
/// tab rows.
///
/// The real question is the FOLDER, not the tab row: if [source] has a
/// project, only offer other tabs pointed at that same project — architect
/// and builder on one project, never a stray unrelated chat. A [source]
/// with no project (an ordinary conversation) keeps every other open tab as
/// a candidate, same as before.
List<T> splitCandidatesFor<T>(
  String sourceId,
  List<T> tabs,
  String Function(T) idOf,
  String Function(T) projectRootOrCwdOf,
) {
  final others = tabs.where((tab) => idOf(tab) != sourceId).toList();
  final sourceMatches = tabs.where((tab) => idOf(tab) == sourceId);
  final sourceRoot = sourceMatches.isEmpty
      ? ''
      : projectRootOrCwdOf(sourceMatches.first);
  if (sourceRoot.isEmpty) return others;
  return others.where((tab) => projectRootOrCwdOf(tab) == sourceRoot).toList();
}

/// Measured on 121 real questions in this machine's transcripts: the old rule
/// offered buttons on 45 of them (37%). This offers them on 106 (87%). Two
/// things were wrong with it.
///
/// It required the question to open with one of twenty approved phrases, so
/// "Start the Windows build now?" — a plain yes-or-no — got nothing.
///
/// And a reply labels its question ("**What I need from you:** want me to
/// publish?"). The label was read as part of the question, so the guard that
/// throws away open questions saw a leading "what" and threw away a yes-or-no
/// question about publishing. That one mistake accounted for 18 of the misses.
///
/// What is still left alone is what should be: "Which do you want?", "Which is
/// it?" — questions no button can answer.
String questionInReply(String reply) {
  final lines = reply
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .toList();
  if (lines.isEmpty) return '';
  // The shape puts the question in the `You:` block, so when there is one it
  // IS the question -- wherever it sits and whatever follows it.
  //
  // Scanning backwards for any line ending in '?' was tried and was wrong: it
  // re-armed a question the same reply had already answered ("Should I do it?
  // ... Done - it is installed."). The label is exact where a search is not.
  var candidate = lines.last;
  for (final line in lines.reversed) {
    if (replyBlockLabel(line) == 'You') {
      final body = replyBlockBody(line);
      if (body.isNotEmpty) candidate = body;
      break;
    }
  }
  var question = candidate
      .replaceAll(RegExp(r'^[\-\*\>\s]+'), '')
      .replaceAll('**', '')
      .trim();
  question = question.replaceFirst(_questionLabel, '').trim();
  if (!question.endsWith('?')) return '';
  if (question.length > 240) return '';
  // Every check below is about the question actually being asked, which is
  // not always the whole candidate: a narration paragraph can open with an
  // unrelated sentence and only turn into a question -- often a rhetorical
  // one aimed at nothing -- in its last clause. Missed 2026-09-08: "The
  // control changes the conclusion. Checking the baseline: how long does
  // the game live when simply launched?" does not OPEN with "how", so the
  // opener guard below let it through, and the buttons then stuck to that
  // rhetorical aside for the rest of the turn (they stay until a newer
  // question replaces them, by design). Isolating the actual asked clause
  // fixes every check at once, not just the opener one.
  final asked = _lastClauseOf(question).toLowerCase();
  if (asked.contains('yes or no') || asked.contains('yes/no')) return question;
  // "A, or B?" is answerable with buttons however it opens.
  if (asked.contains(' or ')) return question;
  // A genuinely open question is not. It ends in '?' like any other, so the
  // opening word is the only thing that separates them.
  for (final opener in const [
    'what ',
    'which ',
    'who ',
    'where ',
    'when ',
    'why ',
    'how ',
  ]) {
    if (asked.startsWith(opener)) return '';
  }
  return question;
}

/// The last sentence or colon-introduced clause of [text] -- the part that is
/// actually being asked, as opposed to whatever narration leads up to it.
///
/// Splits after a `.`, `!`, `?` or `:` that is followed by whitespace (a
/// decimal or a ratio like "6.5" or "2:1" has no space there, so numbers are
/// never split). A one-clause [text] is returned unchanged.
String _lastClauseOf(String text) {
  final parts = text.split(RegExp(r'(?<=[.!?:])\s+'));
  return parts.isEmpty ? text : parts.last.trim();
}

/// The label a reply puts in front of its question, in any of its punctuations:
/// "You: ", "**What I need from you:** ", "What I need from you — one question:".
final RegExp _questionLabel = RegExp(
  r'^(what i need from you|you|question|decision|your call)'
  r'(\s*[—\-]\s*[^:?]{0,40})?\s*[:—\-]\s*',
  caseSensitive: false,
);

/// The buttons to offer for [question], as the full answers they send.
///
/// A question that offers a choice must never fall back to yes and no.
/// Reported against "Want me to build that check tonight, or get you back to
/// testing with Robin first?": "it's asking a yes or no question and
/// following up with a choice that I can't select." Yes answered neither half.
///
/// The old rule only used the named options when each was four words or fewer,
/// which almost none of the real ones are, so nearly every choice collapsed to
/// yes/no. Length is a display problem, not a meaning problem: the full option
/// is what gets sent, and [answerChoiceLabel] shortens what is drawn on it.
///
/// Measured across 121 real questions on this machine: 46 offer a genuine
/// choice and now get its own branches as buttons. The other 67 are yes-or-no
/// shaped and still get Yes / No / Not now.
List<String> answerChoicesFor(String question) {
  const fallback = ['Yes', 'No', 'Not now'];
  final body = question.trim().replaceAll(RegExp(r'\?+$'), '').trim();
  if (body.isEmpty) return const [];
  final lower = body.toLowerCase();
  // "yes or no on this?" is the yes/no question said outright, not a choice
  // between two things called "yes" and "no".
  if (lower.contains('yes or no') || lower.contains('yes/no')) return fallback;
  if (!lower.contains(' or ')) return fallback;

  // The choice usually follows a dash or a colon: "... — keep, or change".
  // Only take the tail when the tail is the part holding the "or".
  final segments = body.split(RegExp(r'\s*[—:]\s*'));
  final tail =
      segments.length > 1 && segments.last.toLowerCase().contains(' or ')
      ? segments.last
      : body;

  var parts = tail
      .split(RegExp(r',?\s+\bor\b\s+'))
      .map((part) => part.trim().replaceAll(RegExp(r'^[\s.,]+|[\s.,]+$'), ''))
      .where((part) => part.isNotEmpty)
      .toList();
  if (parts.length < 2 || parts.length > 3) return fallback;

  // "better, same, or worse" is three options, not two. Split on commas only
  // when every piece stays short — otherwise a comma inside one long option
  // ("Cut the build now, which would also pull in...") shreds it.
  final commaSplit = parts
      .expand((part) => part.split(','))
      .map((part) => part.trim())
      .where((part) => part.isNotEmpty)
      .toList();
  if (commaSplit.length > parts.length &&
      commaSplit.length <= 3 &&
      commaSplit.every((part) => part.split(RegExp(r'\s+')).length <= 3)) {
    parts = commaSplit;
  }

  // EVERY branch loses its question wording, not just the first.
  //
  // "Should the list offer your installed games, or do you want to name the
  // set yourself?" produced two buttons that were themselves questions:
  // "Should the list offer your…" and "Do you want to name the set…".
  // Reported: "they should also be answers, not questions."
  for (var i = 0; i < parts.length; i++) {
    parts[i] = parts[i].replaceFirst(_answerLeadIn, '').trim();
  }
  return [
    for (final part in parts)
      part.isEmpty ? part : part[0].toUpperCase() + part.substring(1),
  ].where((part) => part.isNotEmpty).toList();
}

final RegExp _answerLeadIn = RegExp(
  r'^(want me to|do you want me to|would you like me to|should i|shall i|'
  r'do you want to|do you want|want to|should the|should it|should we|'
  r'would you rather|do you)\s+',
  caseSensitive: false,
);

/// What a choice button reads, when the choice itself is a sentence.
///
/// The full option is what gets sent; this is only what fits on the button.
/// A tooltip carries the whole thing.
String answerChoiceLabel(String choice, {int max = 34}) {
  final clean = choice.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (clean.length <= max) return clean;
  // Cut on a word boundary rather than mid-word.
  final cut = clean.substring(0, max);
  final lastSpace = cut.lastIndexOf(' ');
  final trimmed = (lastSpace > max ~/ 2 ? cut.substring(0, lastSpace) : cut)
      .replaceAll(RegExp(r'[\s,;:\-—]+$'), '');
  return '$trimmed…';
}

/// What actually gets sent when a button is clicked.
///
/// A bare "yes" arriving later says nothing about what it agreed to. Sending
/// the question with it means the answer still means the same thing whether it
/// lands in five seconds or five days, and the agent can see for itself that
/// the question has gone stale.
String answerWithQuestion(String question, String answer) {
  final q = question.trim();
  final a = answer.trim();
  if (a.isEmpty) return '';
  if (q.isEmpty) return a;
  return 'Answering "$q" — $a';
}

/// Hands a file to the desktop's normal opener. Used by the attachment chips
/// on a message bubble, so a picture you sent is one click from being looked
/// at again rather than a dead label.
Future<void> openPathExternally(String path) async {
  final clean = path.trim();
  if (clean.isEmpty) return;
  try {
    await openWithDesktop(clean);
  } catch (_) {
    // A missing opener is not worth interrupting the chat for; the chip's
    // job is to SAY the file was sent, and it still does that.
  }
}

/// One file sent with a message, as a compact chip: icon, name, and a tap to
/// open it. Deliberately small - the point is that the bubble admits the file
/// exists, which it did not do at all before.
/// Mirrors the bridge's own video-suffix list (`ui_is_video_path`), so the
/// bubble labels a clip a clip rather than a generic file.
bool isVideoPath(String path) {
  final lower = path.toLowerCase();
  for (final suffix in const [
    '.avi',
    '.m4v',
    '.mkv',
    '.mov',
    '.mp4',
    '.webm',
  ]) {
    if (lower.endsWith(suffix)) return true;
  }
  return false;
}

/// Every step a finished turn took, for the "steps" toggle under its reply.
///
/// A finished turn showed its answer and nothing else, so what the agent
/// actually did — files read, commands run, images written — was only
/// reachable by finding the Work Log toggle (reported: "even though it did
/// that work....i dont see it").
///
/// Two id shapes have to match, because the app does not refetch when a turn
/// ends: the server writes `<turn>-work-<n>`, while steps that arrived live
/// over the stream are `live-work-<clock>`. So a turn's own steps are found
/// by prefix, and the live ones belong to the newest reply on screen — the
/// only turn that could have produced them this run.
List<WorkLogEntry> turnStepsFor(
  String messageId,
  List<WorkLogEntry> workLog, {
  bool isLatest = false,
}) {
  const agentSuffix = '-agent';
  if (!messageId.endsWith(agentSuffix)) return const [];
  final turnId = messageId.substring(0, messageId.length - agentSuffix.length);
  final own = workLog
      .where(
        (entry) => entry.id.startsWith('$turnId-work-') && isRealStep(entry),
      )
      .toList();
  if (own.isNotEmpty) return own;
  if (!isLatest) return const [];
  return workLog
      .where((entry) => entry.id.startsWith('live-work-') && isRealStep(entry))
      .toList();
}

/// The most recent steps to show inside a running turn's card.
///
/// While an agent works, the chat showed one word — "Working..." — and
/// nothing else, so a turn that was reading files, running commands and
/// writing images looked frozen for minutes (reported: "I've asked crews to
/// work, I see NO movement"). The steps existed the whole time; they were
/// just parked behind the Work Log toggle. This lifts the last few into the
/// card itself.
///
/// Newest last, so it reads like a log. Blank and duplicate-in-a-row entries
/// are dropped — a run of six identical "Read" lines says less than one.
List<String> liveActivityLines(List<WorkLogEntry> workLog, {int max = 4}) {
  if (max <= 0) return const [];
  final lines = <String>[];
  for (final entry in workLog) {
    if (!isRealStep(entry)) continue;
    final text = entry.stepLabel;
    if (text.isEmpty) continue;
    if (lines.isNotEmpty && lines.last == text) continue;
    lines.add(text.length > 110 ? '${text.substring(0, 109)}\u2026' : text);
  }
  if (lines.length <= max) return lines;
  return lines.sublist(lines.length - max);
}

/// Visible work inside a running reply box. The live status itself is drawn
/// beneath the box, so it is never duplicated as assistant-authored text.
String runningReplyContent(List<String> activity) {
  return activity.map((line) => '  · $line').join('\n');
}

/// Whether a work-log row is something the agent DID, worth showing as a step.
///
/// The first version showed the log raw, so a running turn listed the
/// client's own plumbing beside its actions — a `rate_limit_event` JSON blob,
/// `tool_progress` heartbeats, and the agent's own prose narration
/// (reported: "it shouldn't be showing me all this work log crap"). Only real
/// actions count: a tool, a command, a file touched.
///
/// The bridge tags every row: `tool` and `command` are actions, `note` is the
/// agent talking, `system` is the client's own chatter. Raw protocol JSON
/// arrives tagged `system` and is rejected by tag alone, but the leading-brace
/// check stays as a second net — a blob of JSON is never a step whatever it
/// is tagged.
bool isRealStep(WorkLogEntry entry) {
  const actionTypes = {
    'tool',
    'tool_done',
    // "commandExecution" is a command the AGENT ran. "command" is Crews
    // launching the client itself — `$ claude -p --output-format stream-json
    // …`, `$ codex exec <prompt>` — which is our own plumbing on screen, not
    // work the agent did (reported: "this is unacceptable"). The bridge
    // already tells them apart; only the agent's own commands count.
    'commandExecution',
    'file',
    'fileChange',
  };
  // The tag is the reliable signal when it is there (rows the bridge saved);
  // live rows carry the kind in `type` instead.
  final kind = entry.tag.isNotEmpty ? entry.tag : entry.type;
  if (!actionTypes.contains(kind)) return false;
  final text = entry.content.trimLeft();
  if (text.startsWith('{') || text.startsWith('[')) return false;
  return true;
}

String paneForScope(String scope, String pane) {
  if (pane == 'project' && scope != 'project') return 'conversation';
  return pane;
}

/// The project root whose file tree can be fetched immediately after the
/// bridge token loads, from what `initState` restored synchronously.
///
/// The tree needs one thing — the root — but it used to be queued behind
/// /app-state and /projects, two calls it does not depend on, so the project
/// pane sat empty for three round trips instead of one (reported v4.3.4: "the
/// slightest split delay from a blank project format to the open project").
/// Empty means there is nothing to fetch yet and the /projects response
/// decides instead. Pure so the ordering is testable without a live bridge.
String bootProjectTreeRoot({
  required String pane,
  required String selectedRoot,
}) {
  if (pane != 'project') return '';
  return selectedRoot;
}

/// Whether the /projects response should start the file tree, given the boot
/// file may already have started it for the same root. Starting it twice
/// re-clears the pane mid-flight — the very flash this removes.
bool shouldStartProjectTreeFromProjects({
  required String bootRoot,
  required String pane,
  required String alreadyStarted,
}) {
  if (bootRoot.isEmpty || pane != 'project') return false;
  return bootRoot != alreadyStarted;
}

String? projectChatToAutoFocus(
  List<CrewsSession> sessions,
  String root,
  String? activeSessionId,
) {
  final chats = projectChatSessionsForRoot(sessions, root);
  if (chats.isEmpty) return null;
  if (chats.any((chat) => chat.id == activeSessionId)) return null;
  return chats.first.id;
}

/// Project roots with at least one project chat currently sending a turn —
/// the project-tab equivalent of `busyTabIds`, computed once from raw
/// session/sending data so the sidebar row stays a dumb presenter.
Set<String> busyProjectRoots({
  required List<CrewsSession> sessions,
  required Set<String> sendingSessionIds,
}) {
  if (sendingSessionIds.isEmpty) return const {};
  final result = <String>{};
  for (final session in sessions) {
    if (!session.projectChat) continue;
    if (!sendingSessionIds.contains(session.id)) continue;
    final root = projectChatRootForSession(session);
    if (root.isNotEmpty) result.add(_normalizedProjectPath(root));
  }
  return result;
}

String? restoredActiveSessionId(
  List<CrewsWorkspaceTab> tabs,
  List<CrewsSession> sessions,
  int activeIndex,
) {
  final ids = workspaceTabSessionIds(tabs, sessions);
  if (ids.isEmpty) return null;
  final index = activeIndex.clamp(0, ids.length - 1).toInt();
  return ids[index];
}

// ---- Session-owned stream/switch state (contract §3, §5) ------------------
// Pure helpers behind the cross-session-contamination fix: routing decisions
// for a live stream's events, and the empty/loading view a session switch
// must show while its own data is uncached — kept side-effect free so they
// can be regression-tested without a live bridge/stream.

// Computes the next (messages, workLog, artifacts) tuple for `sessionId`'s
// OWN cache entry from `current` — never from whatever session happens to be
// visible. The caller mirrors the result into the live/visible fields only
// when `sessionEventTargetsVisibleSession` says so.
SessionContentEntry nextSessionContentEntry(
  SessionContentEntry? current, {
  List<CrewsMessage>? messages,
  List<WorkLogEntry>? workLog,
  List<ArtifactEntry>? artifacts,
}) {
  final base = current ?? emptySessionContentEntry;
  return (messages ?? base.$1, workLog ?? base.$2, artifacts ?? base.$3);
}

// UI visibility must not affect stream routing (contract §3) — but the
// visible fields (`_messages`/`_workLog`/`_artifacts`) only mirror a
// session's cache entry when that session is the one on screen.
bool sessionEventTargetsVisibleSession(
  String sessionId,
  String? activeSessionId,
) => sessionId == activeSessionId;

// Whether `sessionId` — a SPECIFIC session, not "any" — currently has a turn
// streaming. Pure so the send-gating/UI logic that calls it is testable
// without a live widget tree (contract §4: turns serialize per-session, not
// globally — a running turn in one session must never gate a send/action
// against a different session).
bool isSendingSession(Set<String> sendingSessionIds, String? sessionId) =>
    sessionId != null && sendingSessionIds.contains(sessionId);

// A turn can outlive the window that started it. Queue gating must therefore
// include both streams owned by this window and live turns reported by the
// bridge, otherwise a reopened chat sends into an already-busy session and
// the message never enters its continuation queue.
bool isSessionBusy({
  required Set<String> localSessionIds,
  required Set<String> bridgeSessionIds,
  required String? sessionId,
}) =>
    sessionId != null &&
    (localSessionIds.contains(sessionId) ||
        bridgeSessionIds.contains(sessionId));

// A file drop targets the composer draft, not the turn currently executing.
// Busy state is deliberately absent: attachments are valid input for the next
// queued message while an agent works.
bool composerAcceptsFileDrop({
  required bool enabled,
  required bool selected,
  required bool pickingAttachments,
}) => enabled && selected && !pickingAttachments;

// Sending a prompt normally jumps the view to the plain top-level
// Conversation pane. A project chat's composer lives inside its project
// pane instead — and project chats never get a top tab (product decision
// 2026-07-22) — so sending from one must leave the pane alone rather than
// yank the view out to a pane with nothing selected in the tab strip.
bool sendShouldSwitchToConversationPane(CrewsSession session) =>
    !session.projectChat;

// Whether the view is currently sitting at the bottom.
//
// This decides ONE thing: whether the jump-to-bottom arrow is showing. Visible
// means there is something below the fold; hidden means there is not.
//
// It no longer decides whether arriving text scrolls, because arriving text
// never scrolls. It used to: the view followed while the reader was within this
// tolerance of the bottom, which is exactly where someone reading the newest
// reply sits, so the page was pulled out from under them mid-sentence. Asked
// for directly: "please dont ever let crews shoot text up when new text is
// recieved". The arrow is now the only thing that takes anyone to the bottom.
//
// `distanceFromBottom` is `maxScrollExtent - pixels`.
bool shouldFollowStream(
  double distanceFromBottom, {
  double tolerance = kFollowStreamTolerancePx,
}) => distanceFromBottom <= tolerance;

// Restores a NOT-following user's exact scroll position after a streaming
// frame relaid out the (grown) content beneath them, instead of trusting
// whatever `ListView.builder`'s own extent estimate landed on for an
// off-screen item — that estimate briefly overshoots for a fast-growing
// item outside the cache extent, and correcting it later produces a visible
// snap (reported: "jumping half way up the article"). Clamped to the new
// `maxScrollExtent` only as a defensive floor — content should never
// shrink mid-stream, but this keeps `pixels` valid if it somehow did.
double anchoredScrollPixels(double previousPixels, double maxScrollExtent) =>
    previousPixels > maxScrollExtent ? maxScrollExtent : previousPixels;

// Replaces the last locally-created assistant placeholder (id prefixed
// `local-agent-`) in `messages` with the current streamed content/status.
// Pure so it never touches which session is displayed — the caller decides
// that via `sessionEventTargetsVisibleSession`.
List<CrewsMessage> replaceStreamingAssistantMessages(
  List<CrewsMessage> messages,
  String content,
  String status, {
  int? inputTokens,
  int? outputTokens,
  int? totalTokens,
  int? cacheReadTokens,
  int? toolCallCount,
}) {
  if (messages.isEmpty) return messages;
  final lastIndex = messages.lastIndexWhere(
    (message) =>
        message.role == 'assistant' && message.id.startsWith('local-agent-'),
  );
  if (lastIndex == -1) return messages;
  final updated = [...messages];
  updated[lastIndex] = updated[lastIndex].copyWith(
    content: content,
    status: status,
    inputTokens: inputTokens,
    outputTokens: outputTokens,
    totalTokens: totalTokens,
    cacheReadTokens: cacheReadTokens,
    toolCallCount: toolCallCount,
  );
  return updated;
}

// The stream's terminal status once it closes. Prefers the wire contract's
// `done.status` when the backend actually sent one (§3: "done.status MUST
// reflect the turn's true outcome"). If the stream closed without an
// explicit `done` event, falls back to 'cancelled' when THIS client already
// asked the backend to end the turn via `/stop` — never silently mislabels
// a stopped turn as 'completed' (user repro: a `/stop`-ended turn's bubble
// stuck reading "Working…" forever) — 'completed' otherwise, matching the
// historical (correct-for-the-normal-case) behavior.
String turnTerminalStatus(
  String? doneStatus, {
  bool stopRequested = false,
  bool sawDone = true,
}) {
  final value = (doneStatus ?? '').trim().toLowerCase();
  if (value.isNotEmpty) return value;
  if (stopRequested) return 'cancelled';
  // The stream ended and the backend never said the turn was done. That is
  // not success — it is what happens when the bridge dies mid-turn, and every
  // client runs as a child of the bridge. Defaulting to 'completed' put a
  // green "Done" on a turn that had written 15,507 tokens and no reply at all
  // (reported: "this is a problem fable just says Done"). v4.6.3.
  if (!sawDone) return 'interrupted';
  return 'completed';
}

// mm:ss elapsed label for a running turn's live timer, e.g. "0:07", "12:03".
// Clamped at zero so a `createdAt` that lands a beat after `DateTime.now()`
// (clock skew, or the placeholder being drawn a tick before the timestamp
// settles) can never show a negative time.
String formatElapsed(Duration elapsed) {
  final totalSeconds = elapsed.isNegative ? 0 : elapsed.inSeconds;
  final minutes = totalSeconds ~/ 60;
  final seconds = totalSeconds % 60;
  return '$minutes:${seconds.toString().padLeft(2, '0')}';
}

// Compact token count for the finished-bubble usage line — "1.2k" past
// 1000, exact below it, trimming a trailing ".0" ("1.0k" -> "1k").
String formatTokenCount(int value) {
  if (value < 1000) return '$value';
  final thousands = (value / 100).round() / 10;
  final isWhole = thousands == thousands.roundToDouble();
  final text = isWhole
      ? thousands.toStringAsFixed(0)
      : thousands.toStringAsFixed(1);
  return '${text}k';
}

// The subtle "1.2k in · 450 out" usage line on a finished bubble. Either
// side is omitted when its count is missing or zero. The persisted
// transcript payload forwards `input_tokens` as of v3.8.4 (was previously a
// backend gap, see FINDINGS_OUTSIDE_SCOPE.md — now fixed), so a reloaded
// turn shows both sides same as one that just ran.
/// The model name as it belongs in a one-line footer: short, but never so short
/// that two different models read the same.
///
/// The first version of this collapsed anything containing a family name down to
/// "family version", which turned `gpt-5.6-sol` and `gpt-5.6-terra` both into
/// "gpt 5.6", and `qwen3:8b` and `qwen3:30b-a3b` both into "qwen 3". That
/// destroys the exact distinction this label exists to show. So it now only
/// removes parts that carry no information: a vendor prefix, a trailing release
/// date, and the "claude-" that every Anthropic model shares. Everything else is
/// passed through verbatim.
///
/// Returns '' when unknown, so the footer drops the slot rather than printing a
/// stray separator.
String shortModelLabel(String raw) {
  var name = raw.trim();
  if (name.isEmpty || name.toLowerCase() == 'default') return '';
  // "anthropic/claude-opus-4-5" -> "claude-opus-4-5"
  final slash = name.lastIndexOf('/');
  if (slash >= 0) name = name.substring(slash + 1);
  // "claude-opus-4-5-20260514" -> "claude-opus-4-5". A date is never the thing
  // that distinguishes two models you would care to tell apart.
  name = name.replaceAll(RegExp(r'-\d{6,8}$'), '');
  // Every Anthropic model carries it, so it separates nothing.
  if (name.toLowerCase().startsWith('claude-')) name = name.substring(7);
  return name;
}

String formatTokenSummary({int? inputTokens, int? outputTokens}) {
  final parts = <String>[
    if (inputTokens != null && inputTokens > 0)
      '${formatTokenCount(inputTokens)} in',
    if (outputTokens != null && outputTokens > 0)
      '${formatTokenCount(outputTokens)} out',
  ];
  return parts.join(' · ');
}

// ---- Composer usage/cost strip (v3.8.4) -----------------------------------
// Pure model/pricing/formatting helpers for the slim strip under the
// composer text box. Kept free of BuildContext/State so pricing math,
// accumulation, and formatting are unit-testable without a widget tree —
// see flutter-crews-spike/test/usage_cost_strip_test.dart.

/// Immutable token/tool-call usage for one turn, or an accumulated session
/// total — same shape either way so `accumulateUsage` can fold turns into a
/// running total. `model` carries the raw model string (e.g.
/// `claude-opus-4-8`) needed to price the snapshot; empty when unknown.
/// Folds a finished turn's usage into a running session total. Pure
/// addition on every numeric field; `model` keeps whichever side has a
/// non-empty value, preferring `turn` — so the session total's pricing
/// tracks the most-recently-run model rather than going blank if an
/// earlier turn in the session didn't carry one.
TurnUsageSnapshot accumulateUsage(
  TurnUsageSnapshot total,
  TurnUsageSnapshot turn,
) {
  return TurnUsageSnapshot(
    inputTokens: total.inputTokens + turn.inputTokens,
    cacheReadTokens: total.cacheReadTokens + turn.cacheReadTokens,
    outputTokens: total.outputTokens + turn.outputTokens,
    toolCalls: total.toolCalls + turn.toolCalls,
    toolTokens: total.toolTokens + turn.toolTokens,
    model: turn.model.isNotEmpty ? turn.model : total.model,
    // Cost ADDS across turns: each turn's figure is that turn's own spend,
    // so the session total is their sum. Only meaningful because turns are
    // per-turn now — summing the thread-cumulative numbers Codex used to
    // report would have compounded them (v4.3.3).
    reportedCostUsd:
        (total.reportedCostUsd ?? 0) + (turn.reportedCostUsd ?? 0) > 0
        ? (total.reportedCostUsd ?? 0) + (turn.reportedCostUsd ?? 0)
        : null,
    // Plan usage is a LEVEL, not a quantity — the share of the window used
    // so far. Adding it up would be meaningless, so the latest reading wins.
    planUsedPercent: turn.planUsedPercent ?? total.planUsedPercent,
  );
}

/// Sums every assistant message's usage across a session's loaded
/// transcript into one snapshot — the strip's "session total" once nothing
/// is currently streaming. Pure: takes the already-loaded message list, no
/// I/O, no session lookup.
TurnUsageSnapshot sessionUsageTotalFromMessages(List<CrewsMessage> messages) {
  var total = const TurnUsageSnapshot();
  for (final message in messages) {
    if (message.role != 'assistant') continue;
    total = accumulateUsage(
      total,
      TurnUsageSnapshot(
        inputTokens: message.inputTokens ?? 0,
        cacheReadTokens: message.cacheReadTokens ?? 0,
        outputTokens: message.outputTokens ?? 0,
        toolCalls: message.toolCallCount ?? 0,
        // Recorded per turn since v4.12.0. Without it the session total was
        // whatever the LIVE turn had spent on tools, printed under a "Whole
        // session" label -- the same number twice in one dialog.
        toolTokens: message.toolTokens ?? 0,
        model: message.model,
        reportedCostUsd: message.reportedCostUsd,
        planUsedPercent: message.planUsedPercent,
      ),
    );
  }
  return total;
}

/// The most recently finished turn with any usage/tool data, walking the
/// transcript backwards — or null if the session has none yet (a brand-new
/// session, or one whose only assistant turn errored before usage arrived).
TurnUsageSnapshot? latestTurnUsageFromMessages(List<CrewsMessage> messages) {
  for (final message in messages.reversed) {
    if (message.role != 'assistant') continue;
    final snapshot = TurnUsageSnapshot(
      inputTokens: message.inputTokens ?? 0,
      cacheReadTokens: message.cacheReadTokens ?? 0,
      outputTokens: message.outputTokens ?? 0,
      toolCalls: message.toolCallCount ?? 0,
      model: message.model,
    );
    if (!snapshot.isEmpty) return snapshot;
  }
  return null;
}

/// $/token rates for one priced model tier — already divided down from the
/// $/1M-token sticker price so callers multiply directly by a raw token
/// count instead of dividing by a million at every call site.
/// Looks up per-token pricing for a raw model string (`claude-opus-4-8`,
/// `sonnet`, a bare alias, etc.) — case-insensitive substring match against
/// the four known Claude tiers, tolerant of full model IDs or short
/// aliases (mirrors the server's own `claude_model_alias` matching).
/// Returns null for anything unrecognized, including an empty string, so
/// the caller can render "tokens only, no fake dollars" instead of
/// guessing a price for a model this table doesn't know.
ModelPriceRates? modelPriceRates(String model) {
  final value = model.toLowerCase();
  if (value.isEmpty) return null;
  if (value.contains('fable')) return _fableRates;
  if (value.contains('opus')) return _opusRates;
  if (value.contains('sonnet')) return _sonnetRates;
  if (value.contains('haiku')) return _haikuRates;
  return null;
}

/// True for backends that never bill per token — the generic "local" agent
/// key and Ollama. Kept separate from `modelPriceRates` so the strip can
/// say "$0 local" (an honest, deliberate free) rather than "unknown model"
/// (we don't know the price) for the same $0 outcome.
bool isLocalFreeAgent(String agent) {
  final value = agent.toLowerCase();
  return value == 'local' || value == 'ollama';
}

/// What the strip should render for a priced turn/session: an actual
/// dollar figure, an explicit "free, local" state, or "unknown — no rate
/// to price it with" (tokens still show; no dollar figure is invented).
/// Pure cost math for one usage snapshot: input tokens at the full input
/// rate, cache-read tokens at the discounted 10% rate, output tokens at the
/// full output rate. Deliberately excludes cache-CREATION tokens and any
/// other billing nuance the user didn't ask this strip to price (see
/// CHANGELOG.md v3.8.4) — this is an estimate for the composer strip, not a
/// billing reconciliation.
///
/// This addition is only correct for CLAUDE's usage shape, where
/// `input_tokens` is the uncached remainder and cache reads are a separate
/// field. Codex reports the opposite: its `input_tokens` is the total and
/// `cached_input_tokens` is a subset of it — adding them would count the
/// cached share twice, at ten times its real rate. Codex models have no
/// rates here, so nothing is priced for them today and the strip shows
/// tokens with no dollar figure. Anyone adding Codex rates must subtract the
/// cached share from the input first (v4.3.3).
CostEstimate estimateTurnCostUsd({
  required String agent,
  required TurnUsageSnapshot usage,
}) {
  if (isLocalFreeAgent(agent)) return CostEstimate.freeLocal;
  // A cost the client worked out itself beats anything computed here.
  final reported = usage.reportedCostUsd;
  if (reported != null && reported > 0) {
    return CostEstimate(CostEstimateKind.reported, reported);
  }
  final rates = modelPriceRates(usage.model);
  if (rates == null) return CostEstimate.unknown;
  final usd =
      usage.inputTokens * rates.inputPerToken +
      usage.cacheReadTokens * rates.cacheReadPerToken +
      usage.outputTokens * rates.outputPerToken;
  return CostEstimate(CostEstimateKind.priced, usd);
}

/// Formats a priced dollar amount for the strip. Sub-cent turns are common
/// (a short exchange can cost $0.0031) and `$0.00` would misleadingly read
/// as free, so amounts under a cent get 4 decimal places; a cent or more
/// reads naturally at 2.
String formatUsd(double usd) {
  if (usd <= 0) return '\$0.00';
  if (usd < 0.01) return '\$${usd.toStringAsFixed(4)}';
  return '\$${usd.toStringAsFixed(2)}';
}

/// The strip's one-line cost label for an estimate — null for `unknown` so
/// the caller omits the "Est." segment entirely rather than show a $0.00
/// that isn't actually zero, just unpriced.
String? formatCostEstimate(CostEstimate estimate) {
  return switch (estimate.kind) {
    CostEstimateKind.priced => formatUsd(estimate.usd),
    // Exact — the client reported it. Same formatting; the strip drops the
    // "Est." qualifier for these (see formatUsageStripLine).
    CostEstimateKind.reported => formatUsd(estimate.usd),
    CostEstimateKind.freeLocal => '\$0 local',
    CostEstimateKind.unknown => null,
  };
}

/// Builds one usage-strip line ("In 1.2k (cache 340)  ·  Out 450  ·  3
/// tools  ·  Est. \$0.0123") from a snapshot and an already-computed cost
/// label. Every segment is independently omitted when its value is zero/
/// null, matching `formatTokenSummary`'s precedent for the bubble's own
/// token line. Pure text assembly — no widget dependency — so the display
/// logic is unit-testable on its own. Returns '' when nothing is available.
/// The plan-usage figure for the strip. Whole numbers read as whole
/// numbers; a fraction keeps one decimal so a turn that moved the meter a
/// little doesn't render as a flat 0%.
String formatPlanPercent(double percent) {
  if (percent <= 0) return '0%';
  if (percent >= 10 || percent == percent.roundToDouble()) {
    return '${percent.round()}%';
  }
  return '${percent.toStringAsFixed(1)}%';
}

String formatUsageStripLine({
  required TurnUsageSnapshot? usage,
  String? costLabel,

  /// True when `costLabel` is a figure the client reported rather than one
  /// Crews estimated — the strip then drops the "Est." qualifier, because
  /// calling an exact number an estimate is its own small lie (v4.3.3).
  bool costIsExact = false,
}) {
  if (usage == null || usage.isEmpty) return '';
  final parts = <String>[];
  if (usage.inputTokens > 0) {
    final cache = usage.cacheReadTokens > 0
        ? ' (cache ${formatTokenCount(usage.cacheReadTokens)})'
        : '';
    parts.add('In ${formatTokenCount(usage.inputTokens)}$cache');
  }
  if (usage.outputTokens > 0) {
    parts.add('Out ${formatTokenCount(usage.outputTokens)}');
  }
  if (usage.toolCalls > 0) {
    // v4.0.6: tool count + the tokens tools are eating (server estimate).
    final toolTokens = usage.toolTokens > 0
        ? ' ~${formatTokenCount(usage.toolTokens)}'
        : '';
    parts.add('Tools ${usage.toolCalls}$toolTokens');
  }
  if (costLabel != null) {
    parts.add(costIsExact ? costLabel : 'Est. $costLabel');
  } else if (usage.planUsedPercent != null) {
    // No dollar rate for this client — show the plan meter it reports
    // instead of inventing a price (v4.3.3).
    parts.add('Plan ${formatPlanPercent(usage.planUsedPercent!)}');
  }
  return parts.join('  ·  ');
}

// The view a session switch must show while `cached` is still null: empty
// and "Loading session" — never another session's leftover
// messages/work-log/artifacts (contract §3, assessment C-02). Once cached
// content exists, `sanitize` downgrades any stale in-progress placeholders.
SessionSwitchViewState sessionSwitchViewState(
  SessionContentEntry? cached,
  List<CrewsMessage> Function(List<CrewsMessage> messages) sanitize,
) {
  if (cached == null) {
    return const SessionSwitchViewState(
      messages: [],
      workLog: [],
      artifacts: [],
      status: 'Loading session',
    );
  }
  return SessionSwitchViewState(
    messages: sanitize(cached.$1),
    workLog: cached.$2,
    artifacts: cached.$3,
    status: 'Connected',
  );
}

// ---- Per-session composer draft/attachments (contract §5) -----------------

String draftTextForSession(
  Map<String, String> textBySession,
  String sessionId,
) => textBySession[sessionId] ?? '';

List<String> draftAttachmentsForSession(
  Map<String, List<String>> attachmentsBySession,
  String sessionId,
) => [...?attachmentsBySession[sessionId]];

String mergeFailedComposerText({
  required String failedText,
  required String currentText,
}) {
  final failed = failedText.trim();
  final current = currentText.trim();
  if (failed.isEmpty) return currentText;
  if (current.isEmpty) return failedText;
  if (failed == current) return currentText;
  return '$failedText\n\n$currentText';
}

List<QueuedPrompt> requeueQueuedPromptAtFront(
  QueuedPrompt prompt,
  List<QueuedPrompt> current,
) => [prompt, ...current];

List<String> syncOpenSessionTabIds({
  required List<String> openIds,
  required List<CrewsSession> sessions,
  required String? activeId,
  int maxTabs = _maxOpenSessionTabs,
}) {
  // v3.9.5 (redesign): project chats ARE regular closable top-level
  // tabs again — the top bar holds "what's open", loose or project, and a
  // project chat's tab renders inside its project view. Their durable home
  // is the sidebar (chats nested under each project); closing a tab tucks
  // it away without deleting anything.
  final valid = sessions
      .map((session) => session.id)
      .where((id) => id.isNotEmpty)
      .toSet();
  final result = <String>[];
  for (final id in openIds) {
    if (!valid.contains(id) || result.contains(id)) continue;
    result.add(id);
  }
  if (activeId != null &&
      valid.contains(activeId) &&
      !result.contains(activeId)) {
    result.add(activeId);
  }
  while (result.length > maxTabs) {
    final removable = result.indexWhere((id) => id != activeId);
    if (removable < 0) break;
    result.removeAt(removable);
  }
  return result;
}

List<String> openSessionTabIds({
  required List<String> openIds,
  required List<CrewsSession> sessions,
  required String sessionId,
  int maxTabs = _maxOpenSessionTabs,
}) {
  final synced = syncOpenSessionTabIds(
    openIds: openIds,
    sessions: sessions,
    activeId: null,
    maxTabs: maxTabs,
  );
  // Mirrors the `valid` filter above (v3.9.5: project chats included).
  final valid = sessions.any((session) => session.id == sessionId);
  if (!valid) return synced;
  if (!synced.contains(sessionId)) synced.add(sessionId);
  while (synced.length > maxTabs) {
    final removable = synced.indexWhere((id) => id != sessionId);
    if (removable < 0) break;
    synced.removeAt(removable);
  }
  return synced;
}

List<CrewsSession> sortCrewsSessions(
  List<CrewsSession> sessions,
  SessionSortMode mode,
) {
  final sorted = [...sessions];
  sorted.sort((left, right) {
    switch (mode) {
      case SessionSortMode.newest:
        return _sessionTimestamp(right).compareTo(_sessionTimestamp(left));
      case SessionSortMode.oldest:
        return _sessionTimestamp(left).compareTo(_sessionTimestamp(right));
      case SessionSortMode.az:
        return _compareSessionTitle(left, right);
      case SessionSortMode.za:
        return _compareSessionTitle(right, left);
    }
  });
  return sorted;
}

List<CrewsSession> bulkDeleteSessionCandidates(
  List<CrewsSession> sessions, {
  required String? activeId,
  required SessionBulkDeleteKind kind,
  DateTime? now,
}) {
  if (activeId == null || activeId.isEmpty) return const [];
  final cutoff = (now ?? DateTime.now()).subtract(const Duration(days: 30));
  return sessions.where((session) {
    if (session.id == activeId || session.isWorker) return false;
    if (kind == SessionBulkDeleteKind.others) return true;
    final updated = session.updatedAt;
    return updated != null && updated.isBefore(cutoff);
  }).toList();
}

int _compareSessionTitle(CrewsSession left, CrewsSession right) {
  final titleCompare = left.title.toLowerCase().compareTo(
    right.title.toLowerCase(),
  );
  if (titleCompare != 0) return titleCompare;
  return _sessionTimestamp(right).compareTo(_sessionTimestamp(left));
}

int _sessionTimestamp(CrewsSession session) {
  return session.updatedAt?.millisecondsSinceEpoch ?? 0;
}

String normalizeAgent(String raw) {
  final value = raw.toLowerCase();
  if (value.contains('claude')) return 'claude';
  if (value.contains('codex') || value.contains('gpt')) return 'codex';
  if (value.contains('hermes')) return 'hermes';
  if (value.contains('gemini')) return 'gemini';
  if (value.contains('ollama') || value.contains('local')) return 'local';
  if (value.startsWith('custom-')) return 'local';
  return value.isEmpty ? 'claude' : value;
}

String _formatTime(String iso) {
  final parsed = DateTime.tryParse(iso);
  if (parsed == null) return '';
  return _clockLabel(parsed.toLocal());
}

String _clockLabel(DateTime value) {
  final hour = value.hour == 0
      ? 12
      : (value.hour > 12 ? value.hour - 12 : value.hour);
  final minute = value.minute.toString().padLeft(2, '0');
  final suffix = value.hour >= 12 ? 'PM' : 'AM';
  return '$hour:$minute $suffix';
}

/// Where a new project will actually be made, spelled out before it happens.
///
/// The create box used to say only "Leave empty and a new folder is made for
/// you", which said nothing about WHERE. Reported: "the folder path is
/// dangerous. it shouldn't be creating a new project in the code op folder."
/// Now the dialog shows the real destination as it is typed.
///
/// [typedPath] wins when given. Otherwise the project gets its own folder,
/// named after itself, inside [projectsHome].
String projectCreateDestination({
  required String name,
  required String typedPath,
  required String projectsHome,
}) {
  final typed = typedPath.trim();
  if (typed.isNotEmpty) return typed;
  final home = projectsHome.trim();
  if (home.isEmpty) return '';
  final slug = projectFolderSlug(name);
  if (slug.isEmpty) return home;
  return '$home/$slug';
}

/// The folder name a project gets from its title: lowercase, spaces to dashes,
/// nothing that needs quoting in a shell or breaks on Windows.
String projectFolderSlug(String name) {
  final out = StringBuffer();
  var lastWasDash = false;
  for (final rune in name.trim().toLowerCase().runes) {
    final ch = String.fromCharCode(rune);
    final ok = (rune >= 97 && rune <= 122) || (rune >= 48 && rune <= 57);
    if (ok) {
      out.write(ch);
      lastWasDash = false;
    } else if (!lastWasDash && out.isNotEmpty) {
      out.write('-');
      lastWasDash = true;
    }
  }
  var slug = out.toString();
  while (slug.endsWith('-')) {
    slug = slug.substring(0, slug.length - 1);
  }
  // Must match _project_slug in commands.py exactly, or the folder the dialog
  // promises is not the folder the bridge makes. Cross-checked by a test that
  // runs both rules over the same names.
  return slug.isEmpty ? 'project' : slug;
}

/// The account's own limit, said in the place the agent's answer goes.
///
/// The client writes "You've hit your session limit · resets 11:30pm" as the
/// turn's result, so it arrives in the reply slot and reads like the agent
/// answering. Measured in one CodeOp chat: the same message was re-sent four
/// times in a row against it, because nothing said it was not a reply.
///
/// Returns '' when [reply] is an ordinary answer.
String accountLimitNotice(String reply) {
  final text = reply.trim();
  if (text.isEmpty || text.length > 400) return '';
  final lower = text.toLowerCase();
  const shapes = [
    'hit your session limit',
    'hit your usage limit',
    'session limit reached',
    'usage limit reached',
    'rate limit reached',
    'you have reached your',
    'out of credits',
    'insufficient credits',
  ];
  for (final shape in shapes) {
    if (lower.contains(shape)) return text;
  }
  return '';
}

/// What to tell him when [notice] is his account's limit rather than a reply.
String accountLimitAdvice(String notice) {
  final when = RegExp(
    r'resets?\s+([^\n·|]+)',
    caseSensitive: false,
  ).firstMatch(notice)?.group(1)?.trim();
  final tail = (when == null || when.isEmpty)
      ? 'Sending it again now will hit the same wall.'
      : 'Sending it again before $when will hit the same wall.';
  return 'This is your account saying no, not the agent answering. $tail';
}

/// REMOVED ON PURPOSE: a bar comparing this turn to other turns.
///
/// It filled toward the length most turns in the same conversation take, and
/// warned past the point that only one in ten exceeded. Both figures were
/// real, but what they measured was OTHER work, not this work -- so it drew a
/// moving bar on every single turn including ones with nothing to measure.
///
/// Asked for after watching it: "maybe that loading bar should ONLY appear
/// when I'm working on something that's measurable, not EVERY turn." A bar is
/// a claim that progress is known. Where it is not known, there is no bar.
///
/// What remains is measured: CommandEta times a command against its own past
/// runs, FilesChanging reads the disk, and TurnQuiet carries a real deadline.

/// A long command that is running right now, and how long its past runs took.
///
/// Measured, not estimated. The turn-level bar compares this turn to other
/// turns, which answers "is this unusual" and nothing else — it knows nothing
/// about builds. Asked directly: "obviously it gives me an ETA for a Windows
/// build, so it knows how long it'll take. Is that just an estimate?" It was.
/// This is not: it is the median of the same command's own previous runs.
class CommandEta {
  const CommandEta({
    required this.command,
    required this.expected,
    required this.startedAt,
  });

  final String command;
  final Duration expected;
  final DateTime startedAt;

  Duration elapsedAt(DateTime now) => now.difference(startedAt);

  /// How full the bar is, 0.0 to 1.0.
  double fractionAt(DateTime now) {
    final target = expected.inMilliseconds;
    if (target <= 0) return 0;
    return (elapsedAt(now).inMilliseconds / target).clamp(0.0, 1.0).toDouble();
  }

  /// What it says. A real countdown while it is running to time, then the
  /// truth once it is past — a bar sitting silently at full is how a finished
  /// build and a hung one look identical.
  String labelAt(DateTime now) {
    final left = expected - elapsedAt(now);
    if (left.inSeconds > 0) return '${formatElapsed(left)} left';
    final over = elapsedAt(now) - expected;
    if (over.inSeconds < 30) return 'due now';
    return 'over by ${formatElapsed(over)}';
  }
}

/// A turn that has gone quiet: what it is waiting on, and when Crews will end
/// it if nothing changes.
///
/// The question this exists to kill: "is it stuck? is it working? I'm still in
/// limbo." A turn waiting on a delegated agent looked exactly like a turn that
/// had died — the same frozen command, the same red bar — and there was
/// nothing on screen saying a background agent was even running, or that a
/// ceiling existed at all.
class TurnQuiet {
  const TurnQuiet({
    required this.idle,
    required this.deadline,
    this.backgroundPending = 0,
    this.waitingOn = '',
  });

  /// How long since the agent last produced anything.
  final Duration idle;

  /// How long the silence may run before Crews stops the turn. Never zero: the
  /// bridge always has a ceiling, so "stuck forever" is not a state that
  /// exists.
  final Duration deadline;

  /// Delegated agents still working. Silence with one of these running is
  /// normal; silence with none is the shape of a hang.
  final int backgroundPending;

  /// The tool the model is blocked on, if it named one.
  final String waitingOn;

  bool get waitingOnHelper => backgroundPending > 0;

  Duration get left => deadline - idle;
}

/// One line saying exactly where a quiet turn stands.
String turnQuietLabel(TurnQuiet quiet) {
  final left = quiet.left;
  final until = left.inSeconds > 0
      ? 'stopping it in ${formatElapsed(left)} if nothing comes back'
      : 'stopping it now';
  if (quiet.waitingOnHelper) {
    final n = quiet.backgroundPending;
    final helpers = n == 1 ? 'a helper' : '$n helpers';
    return 'Waiting on $helpers · quiet ${formatElapsed(quiet.idle)} · $until';
  }
  final on = quiet.waitingOn.trim();
  final what = on.isEmpty
      ? ''
      : ' on ${on.length > 40 ? '${on.substring(0, 39)}…' : on}';
  return 'Quiet ${formatElapsed(quiet.idle)}$what · $until';
}

/// Whether the silence is worth colouring as a problem.
///
/// Waiting on a delegated agent is not a fault however long it takes, so it
/// stays the ordinary colour. Silence with nothing running is what deserves
/// attention — and even then only once it is closer to the ceiling than not.
bool turnQuietIsWorrying(TurnQuiet quiet) {
  if (quiet.waitingOnHelper) return false;
  // Blocked on a tool that is STILL RUNNING is not silence, it is waiting --
  // an ssh into a build machine produces nothing for twenty minutes and that
  // is the command working exactly as intended. Red went on anyway: "and now
  // it's red????" Red has to mean "nothing is happening", or it means nothing
  // at all.
  if (quiet.waitingOn.trim().isNotEmpty) return false;
  final deadline = quiet.deadline.inMilliseconds;
  if (deadline <= 0) return false;
  return quiet.idle.inMilliseconds > deadline * 0.5;
}

/// The block a reply line belongs to, or '' when it is ordinary prose.
///
/// The five blocks are the whole point of the shape, and they were rendered as
/// plain sentences that happened to start with a word and a colon. Reported:
/// "the words are separated enough, perhaps we need an underline or bigger
/// text... it just doesn't feel right." They read as a paragraph because
/// nothing said they were headings.
String replyBlockLabel(String line) {
  final text = line.trimLeft();
  for (final label in const ['Complete', 'Found', 'Next', 'Suggest', 'You']) {
    // Bold or bare, both appear: "**Complete:** x" and "Complete: x".
    if (text.startsWith('$label:') || text.startsWith('**$label:**')) {
      return label;
    }
  }
  return '';
}

/// What follows the label on that line.
String replyBlockBody(String line) {
  final label = replyBlockLabel(line);
  if (label.isEmpty) return line;
  var rest = line.trimLeft();
  rest = rest.startsWith('**')
      ? rest.substring('**$label:**'.length)
      : rest.substring('$label:'.length);
  return rest.trim();
}

/// NOT BUILT ON PURPOSE: a countdown against a time the agent promised.
///
/// The obvious feature, asked for directly: "if it has 8 minutes left in
/// Windows, where's the 8 minute load bar? How does it know that?"
///
/// It was written and then deleted, because the very next message proved why.
/// The agent had said "about 8 more minutes for Windows" and the build was not
/// running at all -- the virtual machine was shut off. A countdown against
/// that promise would have drawn a confident, moving, entirely fictional bar
/// for eight minutes.
///
/// A progress bar is a claim that something is happening. The agent's word is
/// not evidence that anything is; only a measurement is. So the bar is drawn
/// from commands Crews has timed itself (see CommandEta), and from nothing
/// else. Where Crews cannot measure, it says nothing rather than repeating a
/// guess in a shape that looks like fact.

/// Files that changed on disk in the last few seconds.
///
/// The only progress signal that does not depend on the agent telling the
/// truth. A command's output arrives only when it finishes, and an agent's
/// estimate can be wrong about a build that already died — but a file with a
/// new timestamp is a fact.
class FilesChanging {
  const FilesChanging({
    required this.paths,
    required this.count,
    required this.at,
  });

  final List<String> paths;
  final int count;
  final DateTime at;

  /// Stale after a few sweeps with nothing new, so a finished build stops
  /// claiming to be writing files.
  bool freshAt(DateTime now) =>
      now.difference(at) < const Duration(seconds: 12);
}

/// One line naming what is being written right now.
String filesChangingLabel(FilesChanging changing) {
  final first = changing.paths.first.split('/').last;
  if (changing.count <= 1) return 'writing $first';
  return 'writing $first +${changing.count - 1} more';
}

// BUILD 60: the two transport details the single accepted enum cannot tell
// apart (both stop under turnError). One place for wording, so the rail
// status and the stop-reason bar can never drift.
const String kCrewDetailTargetBusy = 'Stopped: the target session is busy';
const String kCrewDetailDeliveryFailed =
    'Stopped: the delivery could not be confirmed';

typedef CrewStopInfo = ({
  String status,
  String explain,
  bool showContinue,
  bool resumable,
});

/// Plain wording and resumability for one stop state. Resumable means a
/// Continue press may safely try to go on (Auto and a real candidate are
/// checked by the caller); every other reason needs a deliberate action.
CrewStopInfo crewStopInfo({
  required RelayAutopilotStopReason? reason,
  String? detail,
}) {
  if (detail == kCrewDetailTargetBusy) {
    return (
      status: detail!,
      explain:
          'The other chat is busy. The handoff is queued and goes through '
          'when it is free.',
      showContinue: true,
      resumable: true,
    );
  }
  if (detail == kCrewDetailDeliveryFailed) {
    return (
      status: detail!,
      explain:
          'The handoff could not be confirmed. Continue retries that same '
          'handoff once.',
      showContinue: true,
      resumable: true,
    );
  }
  switch (reason) {
    case RelayAutopilotStopReason.ownerInput:
      return (
        status: 'Waiting on you',
        explain:
            'A message you wrote is still in a chat box. Send or clear it, '
            'then press Start.',
        showContinue: true,
        resumable: false,
      );
    case RelayAutopilotStopReason.unansweredQuestion:
      return (
        status: 'Waiting on you',
        explain: 'An agent asked a question that has no answer yet.',
        showContinue: true,
        resumable: false,
      );
    case RelayAutopilotStopReason.complete:
      return (
        status: 'All done',
        explain: 'The crew was marked finished.',
        showContinue: false,
        resumable: false,
      );
    case RelayAutopilotStopReason.turnError:
      return (
        status: 'Stopped: a turn ended in an error',
        explain: 'A chat turn ended in an error, so nothing was sent.',
        showContinue: true,
        resumable: false,
      );
    case RelayAutopilotStopReason.limitReached:
      return (
        status: 'Stopped: a usage limit was reached',
        explain:
            'A usage limit was reached. Continue checks again before it '
            'sends anything.',
        showContinue: true,
        resumable: true,
      );
    case RelayAutopilotStopReason.malformedHandoff:
      return (
        status: 'Stopped: the last reply was not a valid handoff',
        explain: 'The last reply had no valid handoff, so nothing was sent.',
        showContinue: true,
        resumable: false,
      );
    case RelayAutopilotStopReason.repeatedRound:
      return (
        status: 'Stopped: waiting for a new round',
        explain: 'That round was already handed over. Nothing is sent again.',
        showContinue: true,
        resumable: false,
      );
    case RelayAutopilotStopReason.coordinatorInput:
      return (
        status: 'Paused',
        explain:
            'Paused for the Coordinator. Nothing is sent until they '
            'answer.',
        showContinue: true,
        resumable: false,
      );
    case RelayAutopilotStopReason.paused:
    case null:
      return (
        status: 'Paused',
        explain: 'Nothing more is sent until you press Continue.',
        showContinue: true,
        resumable: true,
      );
  }
}
