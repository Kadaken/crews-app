# Third-party notices

## Flutter and direct dependencies

Crews's desktop shell is built on Flutter (BSD-3-Clause)
and uses the following direct packages:

- flutter_svg — MIT
- file_selector — BSD-3-Clause
- desktop_drop — Apache-2.0
- highlight — MIT
- super_drag_and_drop — MIT
- super_clipboard — MIT
- pdfrx — MIT (Copyright Takashi Kawasaki)

The generated `data/flutter_assets/NOTICES.Z` file, bundled with every
build, is the complete notice set for Flutter and every one of its
transitive dependencies (this file lists only the direct ones by name).

### Windows runtime

On Windows, Crews's terminal support installs `pywinpty` (MIT) as a
separate Python runtime dependency. Pillow is used only by unshipped
icon-source build tooling and is not part of the shipped runtime on any
platform.

The Windows package also bundles three Microsoft Visual C++ runtime
files beside the executable — `msvcp140.dll`, `vcruntime140.dll`, and
`vcruntime140_1.dll` — copied unmodified from the licensed Visual Studio
Redistributable directory (`VCToolsRedistDir`) for app-local deployment,
never from a machine's own installed copy. These are Microsoft's own
proprietary redistributable components, governed by Microsoft's own
redistribution and deployment terms rather than an open-source license:

- <https://learn.microsoft.com/en-us/visualstudio/releases/2026/redistribution>
- <https://learn.microsoft.com/en-us/cpp/windows/determining-which-dlls-to-redistribute?view=msvc-170>

## Bundled fonts

Crews bundles nine font families, all redistributed under the SIL Open
Font License 1.1. The complete license text is included as
`OFL-1.1.txt`.

- JetBrains Mono — Copyright JetBrains; SIL Open Font License 1.1.
  Source: <https://github.com/JetBrains/JetBrainsMono>
- Source Code Pro — Copyright Adobe, with Reserved Font Name "Source"; SIL
  Open Font License 1.1. Source:
  <https://github.com/adobe-fonts/source-code-pro>
- Lexend — Copyright Thomas Jockin, with Reserved Font Name "Lexend"; SIL
  Open Font License 1.1. Source: <https://github.com/googlefonts/lexend>
- Atkinson Hyperlegible — Copyright the Braille Institute of America; SIL
  Open Font License 1.1. Source:
  <https://brailleinstitute.org/freefont>
- Comic Neue — Copyright Craig Rozynski, with Reserved Font Name "Comic
  Neue"; SIL Open Font License 1.1. Source:
  <https://github.com/crozynski/comicneue>
- VT323 — designed by Peter Hull, distributed by Google Fonts; SIL Open
  Font License 1.1. Source: <https://fonts.google.com/specimen/VT323>
- Cascadia Mono — Copyright Microsoft Corporation; SIL Open Font License
  1.1. Source: <https://github.com/microsoft/cascadia-code>
- Noto Sans — Copyright Google; SIL Open Font License 1.1. Source:
  <https://fonts.google.com/noto/specimen/Noto+Sans>
- Noto Sans Mono — Copyright Google; SIL Open Font License 1.1. Source:
  <https://fonts.google.com/noto/specimen/Noto+Sans+Mono>

## Agent/provider icons

Six of the seven provider-identification SVGs under
`app/assets/agent-icons/` are drawn from LobeHub's Lobe Icons collection
(<https://github.com/lobehub/lobe-icons>), MIT licensed. The full
upstream license text, with its `Copyright (c) 2023 LobeHub` notice, is
included as `LOBE_ICONS_MIT.txt`.

- `claudecode-color.svg` — Lobe Icons collection
- `codex-color.svg` — Lobe Icons collection
- `gemini-color.svg` — Lobe Icons collection
- `ollama.svg` — Lobe Icons collection
- `openai.svg` — Lobe Icons collection
- `qwen-color.svg` — Lobe Icons collection

### Confirmed upstream provenance

Each of the six files above was compared byte-for-byte against the
primary Lobe Icons repository at tree
`a94750e3f5f8fc33757b839d85030e742284e43a`
(<https://github.com/lobehub/lobe-icons>) and matches exactly:

- `claudecode-color.svg` — matches upstream
  `packages/static-svg/icons/claudecode-color.svg`
- `codex-color.svg` — matches upstream
  `packages/static-svg/icons/codex-color.svg`
- `gemini-color.svg` — matches upstream
  `packages/static-svg/icons/gemini-color.svg`
- `ollama.svg` — matches upstream `packages/static-svg/icons/ollama.svg`
- `openai.svg` — matches upstream `packages/static-svg/icons/openai.svg`
- `qwen-color.svg` — matches upstream
  `packages/static-svg/icons/qwen-color.svg`

`hermes.svg` is not one of the six files matched above, and its source
and license are not yet established. No origin is claimed for it here.
Whether to keep, replace, or remove it is an open decision, not resolved
by this notice.

Provider names and logos identify compatibility with independently
installed clients only. Anthropic, OpenAI, Google, Ollama, Alibaba
(Qwen), and their marks belong to their respective owners. Crews is not
endorsed by, and has no sponsorship or affiliation agreement with, any
of those providers.
