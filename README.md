# Addict

**One app, one hotkey for words and sentences.** Select a word in any
app and press the shortcut to open its dictionary entry. Select a sentence
and press the same shortcut to translate it. Press **Esc** to get back to
what you were doing.

Addict is a native dictionary and translator for **macOS and Linux**.
It’s designed to open instantly and use little memory while idle.
Closing the panel leaves Addict running, so the next lookup skips app
startup. Turn on **Settings → Start at login** to have it ready when you
sign in.

Read **English, Spanish, Catalan and Russian**. Dictionary lookup and
screen text recognition work offline. Sentence and contextual translations
use your DeepL API key and depend on the network.

[Download the latest release](https://github.com/doqhu/addict/releases/latest) ·
[Install](#install) · [First lookup](#first-lookup) · [Dictionaries](#dictionaries)

![Addict showing the Russian translation of t'agradava in a Catalan sentence](docs/screenshot.png)

## Features

**From a sentence to a single word.** Click any word in the original
sentence to see its translation in context alongside its dictionary entry.

For example, Spanish *banco* can mean a bench or a
bank. Select *Me senté en un banco del parque* and press the shortcut to
translate the sentence. Click **banco** in the original text and Addict
sends the word to DeepL with that sentence as context. Try the same word in
*Fui al banco a sacar dinero* and compare the two translations.

- **Look up the word as you found it.** Addict checks inflected forms and
  their dictionary entries. Explore meanings, synonyms, phonetic
  transcriptions and recordings where available. If a definition is
  unfamiliar, you can translate that too.
- **Read offline.** Download dictionaries for English, Spanish, Catalan
  and Russian. Word lookup and screen text recognition (OCR) run locally
  without an API key.
- **Read subtitles, scans and screenshots.** Pause a video, press the
  capture shortcut and drag over a subtitle. You can edit the recognized
  text and look up individual words just as you would with a selection.

## Install

Choose a file from the [latest release](https://github.com/doqhu/addict/releases/latest).
Replace `<version>` below with the release number without the leading `v`.

| Platform | Download | Setup |
| --- | --- | --- |
| macOS 15.2 or later, Apple silicon or Intel | `Addict-<version>.dmg` | [Mac](#mac) |
| Linux x86_64 | `Addict-<version>-x86_64.AppImage` | [AppImage](#appimage) |
| Linux x86_64 with Flatpak | `Addict-<version>-x86_64.flatpak` | [Flatpak bundle](#flatpak-bundle) |

### Mac

Open the notarized disk image, drag **Addict** to **Applications** and
launch it. Use the menu bar icon to open **Settings…** or **Check for
Updates…**.

- Press **⌃⌥A** to read a selection or the clipboard. Allow Accessibility
  for selection lookup; since macOS 27.3 this page is called System & App
  Protection Override. You can also copy text and look it up from the
  permission prompt without granting access.
- Press **⌃⌥⇧A** to capture a screen region. Allow screen recording when
  prompted. Change either shortcut in **Settings → Shortcuts**.

### Linux

Check the [desktop requirements](#linux-requirements), then follow the
[AppImage](#appimage) or [Flatpak](#flatpak-bundle) instructions below.
On GNOME, confirm the [shortcuts](#shortcuts) on first launch. On Hyprland,
[bind them in your configuration](#hyprland).

## First lookup

1. Download the dictionaries offered on first launch. You can also do this
   later in **Settings → Dictionaries → Download dictionaries**.
2. In **Settings → My language**, choose the language you want to translate
   into (Russian by default). The three buttons in the lookup window
   switch between the other languages. For English output, you can choose
   US or British spelling in Settings.
   Addict's own texts follow the language of your desktop when it is English,
   Spanish, Catalan or Russian; **Interface language** in Settings sets
   another one.
3. Select a word in your browser or document and press the lookup shortcut.
   If the current dictionary has no match, Addict tries the other two
   reading languages. With no selection, it can read the clipboard.
4. For sentence translations, words in context and translated definitions,
   add your own **DeepL API key** in Settings. Online translation works
   between any two of the four languages.

With a key configured, Addict automatically sends sentences from selections,
the clipboard or screen captures to DeepL. Turn off **Translate sentence
at once** to wait until you click a word. Addict caches translations on
disk for up to 90 days after their last use. Pronunciation recordings from
Wikimedia Commons also need an internet connection.

## Linux requirements

- Linux with GNOME 48 or later on Wayland, which has the GlobalShortcuts
  portal. Hyprland works with `xdg-desktop-portal-hyprland` and a few lines of
  its configuration (see [Hyprland](#hyprland)). KDE Plasma 6 may work but is
  not tested.
- GTK 4.20 or later. On a distribution with older GTK, such as Debian 13 or
  Ubuntu 24.04, the build from source fails; use the AppImage or the Flatpak
  bundle (see Install).
- Tesseract, with the data of English, Spanish, Catalan and Russian, for
  Capture only.
- The top-bar icon needs a StatusNotifierItem host; on GNOME, the AppIndicator
  extension. Without one, Addict runs without the icon.

Each Linux download has a matching `.sha256` file. Addict is not on
Flathub yet.

### AppImage

The AppImage was tried on GNOME with Debian 13 and Ubuntu 24.04. It needs no
FUSE, and carries GTK and Tesseract, so it works where GTK is too old for a
build from source.

1. Download `Addict-<version>-x86_64.AppImage` and
   `Addict-<version>-x86_64.AppImage.sha256` from the release, and check
   the download:

   ```sh
   sha256sum --check Addict-<version>-x86_64.AppImage.sha256
   ```

2. Make it executable and start it:

   ```sh
   chmod +x Addict-<version>-x86_64.AppImage
   ./Addict-<version>-x86_64.AppImage
   ```

3. To add it to the application menu, open the file with
   [Gear Lever](https://flathub.org/apps/it.mijorus.gearlever) and let it
   integrate the app, or run `./Addict-<version>-x86_64.AppImage install`,
   which writes the same kind of desktop entry as a source build. Keep the
   file where it is: the entry names its path, so after moving it run
   `install` again.

To update, download the new release's AppImage and use it in place of the old
one. Addict does not update itself. Settings, the dictionaries and the cache
stay where they are.

On Ubuntu 24.04, whose desktop portal is older, the AppImage starts and looks
words up, but Capture gives no text and Start at login is unavailable.

The release also carries what the AppImage's licenses require: its
corresponding sources (`Addict-<version>-x86_64.AppImage.sources.tar.00`, ...)
and the files of its build, described in
[docs/release.md](docs/release.md).

### Flatpak bundle

Download `Addict-<version>-x86_64.flatpak` and its `.sha256` file, then:

```sh
sha256sum --check Addict-<version>-x86_64.flatpak.sha256
flatpak install --user Addict-<version>-x86_64.flatpak
flatpak run io.github.doqhu.Addict
```

The bundle needs the GNOME runtime, which Flatpak installs from a remote
such as Flathub, so set that remote up first if you have not. A bundle does
not update itself: install the next release's bundle the same way. Before you
switch from a source build or an AppImage, see
[Switching to the Flatpak](#switching-to-the-flatpak).

## Build from source

For macOS, follow the [Mac build and test instructions](macos/Tests/README.md).
The steps below build the Linux app.

On Fedora 43, install the build tools and Tesseract:

```sh
sudo dnf install git gcc pkgconf-pkg-config gtk4-devel rust cargo \
    tesseract tesseract-langpack-eng tesseract-langpack-spa \
    tesseract-langpack-cat tesseract-langpack-rus
```

Other distributions need the same: a C compiler, `pkg-config`, the GTK 4.20
development files, a recent stable Rust with Cargo (1.85 at least, for edition
2024), and Tesseract. Then build:

```sh
git clone https://github.com/doqhu/addict.git
cd addict
cargo build --release --locked
```

The program is `target/release/addict`. Register it with the desktop and
start it:

```sh
target/release/addict install
target/release/addict
```

`addict install` writes a desktop entry and the app icons into your home
directory, so Addict appears among your applications. The entry names the
program by its full path, so run `install` again if you move the program.
`addict uninstall` removes what `install` wrote, and turns off login startup
first (see [Start at login](#start-at-login)).

### Where Addict finds Tesseract

Addict runs the program named in `~/.config/addict/tesseract` if that file
exists, else `tesseract` in the directory of the `addict` program, else
`tesseract` on `PATH`. It reads the language data from the directory named in
`~/.config/addict/tessdata` if that file exists, else from `../share/tessdata`
resolved from the directory of the `addict` program (for `/app/bin/addict`,
`/app/share/tessdata`), else from where Tesseract looks by itself
(`TESSDATA_PREFIX` is honoured). Each file holds an absolute path on its first
nonblank line; a relative path, or a file that cannot be read, is ignored. A
build from source with the system Tesseract needs neither file.

## Use

On Linux, launching Addict opens the main window even if the app is already running.
Closing the window or pressing Esc keeps Addict running for its shortcuts.
Open Settings from the window's main menu or from the top-bar menu; the
top-bar icon is optional.

### Shortcuts

On the first start, the desktop asks you to confirm the shortcuts. The
clipboard shortcut suggests Super+Q and keeps a key you have already
assigned. The screenshot shortcut has no suggested key: open Settings →
Configure shortcuts… and give Screen region (OCR) a free key. Ubuntu's dock
uses Super+Q, so choose another key there. The desktop portal owns both
keys, and Settings shows any change at once.

Some desktop portals, stock GNOME among them, have no dialog to reopen later.
There, Configure shortcuts… registers both shortcuts again under new IDs, so
the desktop shows its dialog again with the current keys filled in;
cancelling it leaves the keys as they were. Addict keeps the current IDs in
`shortcut-generation` in its configuration directory.

The screenshot shortcut opens the area picker even while the window is
closed. Choose an area and its text appears in the window, read in the
reading language, ready to edit. Cancelling starts no OCR and no
translation.

If a capture ends without a picture, the window opens with a line that says
what happened, and Capture has the focus: press Enter to try again. If the
shortcut is not bound, Retry has the focus instead. The window opens after
Esc as well, because GNOME reports Esc and a real failure the same way. GNOME
asks for no permission for an interactive screenshot, so there is nothing to
grant.

### Start at login

Turn on Settings → Start at login. Addict asks the desktop's Background
portal to start it silently at each login, both in the Flatpak and in a
source build. A source build must run `addict install` first: the portal
knows Addict by the desktop entry it writes. The portal cannot be asked what
is set, so the switch shows what the portal last confirmed. If the two drift
apart, for instance after you move the program or delete the entry by hand,
turn the switch off and on again.

An older version of Addict wrote its own login entry, which keeps starting
Addict and may open the window at each login. A source build then shows the
switch on, with a line saying so; turning it off and on replaces that entry
with the portal's.

`addict --background` (or `flatpak run io.github.doqhu.Addict --background`)
is the silent launch used at login. It stays silent even if the shortcuts
cannot be set up; launch Addict normally to see the problem and Retry. The
flag does not set up login startup; the switch in Settings does.

`addict uninstall` asks the portal to remove Addict's login entry before it
removes anything else. If the portal is unavailable or refuses, it removes
nothing and names the file. A file of that name that Addict did not write,
or a symlink, is left alone, and the portal is not asked.

### Switching to the Flatpak

Before you switch from a source build or an AppImage to a Flatpak of Addict
(a release bundle, Flathub, or a build from `packaging/flatpak`), run
`addict uninstall` (for an AppImage, `./Addict-<version>-x86_64.AppImage
uninstall`) and quit the running Addict: choose Exit in its top-bar menu, or
run `pkill -x addict` when there is no icon. Otherwise the entry `install`
wrote hides the Flatpak's, and the running Addict answers in place of the
Flatpak.

## Dictionaries

Offline translation coverage depends on the language pair.

| Reading language | Available offline |
| --- | --- |
| English | Russian translations |
| Spanish or Catalan | Russian translations and English glosses |
| Russian | English, Spanish and Catalan translations |

For other pairs, you can still read dictionary definitions offline. When
Russian is your language, looking up a Russian word translates it into
the selected reading language.

### Download or import dictionaries

On first launch, Addict offers to download dictionary indexes.
Settings → Dictionaries → Download dictionaries checks
all published indexes and offers only missing or unreadable files. You can use
it after choosing Not now, or to restore a deleted or damaged index; healthy
files, including manually imported editions, are kept. To import an upstream
file yourself, download one from the table below, open Settings →
Dictionaries → Import file…, and choose it. Addict builds its index in the
background and shows the result beside the button. A new dictionary is used
from the next lookup; a new edition of one already in use, after a restart.

Use this in-app route for Flatpak: its file chooser grants access to the
selected download through the desktop portal, with no additional filesystem
permissions. The command line remains available for a build from source:

```sh
target/release/addict import ~/Downloads/english-wordnet-2025.xml.gz
```

Addict accepts only these exact editions: it checks each file's size and
SHA-256 before it writes anything. The Kaikki files are the exception: Kaikki
replaces them about every week, so Addict accepts any edition of them by its
content (it must read as a Kaikki file and hold at least 10,000 headwords),
but only under its upstream name, as linked below; the older name
`kaikki.org-dictionary-Español.jsonl.gz` is accepted too. Such an index is
dated by the file's modification time. One index is enough to start, and the
window says which ones are missing. On macOS, indexes live in
`~/Library/Application Support/addict/data`. On Linux, the default is
`~/.local/share/addict` or `~/.var/app/io.github.doqhu.Addict/data/addict`
for Flatpak.

| Language | What it gives | File |
|----------|---------------|------|
| English | definitions and synonyms | [english-wordnet-2025.xml.gz][oewn] |
| English | Russian translations | [freedict-eng-rus-2025.11.23.src.tar.xz][freedict] |
| Spanish | Russian translations | [es-ru.sqlite3][es-ru] |
| Spanish | definitions and synonyms | [es-extract.jsonl.gz][kaikki-es] |
| Spanish | synonyms | [omw-es-2.0.tar.xz][omw-es] |
| Spanish | English glosses | [kaikki.org-dictionary-Spanish.jsonl.gz][kaikki-en-spanish] |
| Catalan | Russian translations | [ca-ru.sqlite3][ca-ru] |
| Catalan | definitions | [ca_dbnary_ontolex_2026-10-01.ttl.bz2][dbnary-ca] |
| Catalan | synonyms | [th_ca_ES.dat][sinonims-cat] |
| Catalan | English glosses | [kaikki.org-dictionary-Catalan.jsonl.gz][kaikki-en-catalan] |
| Russian | definitions, synonyms, IPA and word forms from Kaikki.org’s Russian Wiktionary extract | [raw-wiktextract-data.jsonl.gz][kaikki-ru] |
| Russian | English translations | [ru-en.sqlite3][ru-en] |
| Russian | Spanish translations | [ru-es.sqlite3][ru-es] |
| Russian | Catalan translations | [ru-ca.sqlite3][ru-ca] |

[CREDITS](CREDITS) names the authors and the license of each source.

[oewn]: https://github.com/globalwordnet/english-wordnet/releases/download/2025-edition/english-wordnet-2025.xml.gz
[freedict]: https://download.freedict.org/dictionaries/eng-rus/2025.11.23/freedict-eng-rus-2025.11.23.src.tar.xz
[es-ru]: https://download.wikdict.com/dictionaries/sqlite/2_2026-06/es-ru.sqlite3
[kaikki-es]: https://kaikki.org/dictionary/downloads/es/es-extract.jsonl.gz
[omw-es]: https://github.com/omwn/omw-data/releases/download/v2.0/omw-es-2.0.tar.xz
[kaikki-en-spanish]: https://kaikki.org/dictionary/Spanish/kaikki.org-dictionary-Spanish.jsonl.gz
[ca-ru]: https://download.wikdict.com/dictionaries/sqlite/2_2026-06/ca-ru.sqlite3
[dbnary-ca]: https://kaiko.getalp.org/static/ontolex/ca/ca_dbnary_ontolex_2026-10-01.ttl.bz2
[sinonims-cat]: https://github.com/Softcatala/sinonims-cat/releases/download/2.3.2/th_ca_ES.dat
[kaikki-en-catalan]: https://kaikki.org/dictionary/Catalan/kaikki.org-dictionary-Catalan.jsonl.gz
[kaikki-ru]: https://kaikki.org/ruwiktionary/raw-wiktextract-data.jsonl.gz
[ru-en]: https://download.wikdict.com/dictionaries/sqlite/2_2026-06/ru-en.sqlite3
[ru-es]: https://download.wikdict.com/dictionaries/sqlite/2_2026-06/ru-es.sqlite3
[ru-ca]: https://download.wikdict.com/dictionaries/sqlite/2_2026-06/ru-ca.sqlite3

## Configuration

On macOS, Addict stores the DeepL key in Keychain, settings in
`~/Library/Application Support/addict/config` and cached translations in
`~/Library/Caches/addict`.

### Linux settings

Addict keeps its settings as small files in `~/.config/addict`
(`$XDG_CONFIG_HOME/addict` when that is set; for the Flatpak,
`~/.var/app/io.github.doqhu.Addict/config/addict`). Settings writes most of
them, so you rarely need to edit one:

- `deepl.key` -- the DeepL API key. Addict loads it in the background at
  startup and refuses files with permissions beyond `0600`. Saving a key
  in Settings writes the file with mode `0600` and applies the key to the
  next DeepL request. Restart Addict after editing the file directly.
- `tesseract`, `tessdata` -- where to find Tesseract and its data (see above).
- `vulkan-drivers` -- which Vulkan driver GTK uses. By default Addict picks
  the driver of the GPU that drives the display, so a sleeping discrete GPU
  stays asleep. `all` turns this off; any other line, such as `nvidia_icd*`,
  is used as is.
- `language` -- the reading language, written when you switch it in the
  window.
- `my-language` -- your language, the language of translation: `en`, `es`,
  `ca` or `ru`, written when you choose it in Settings. Without the file it is
  Russian.
- `english` -- the spelling of English for online translations, `us` or `gb`,
  written when you choose it in Settings. Without the file it is US.
- `interface-language` -- the language of Addict's own texts: `system`, `en`,
  `es`, `ca` or `ru`, written when you choose it in Settings. Without the file
  it is `system`, the language of your desktop, or English when Addict has no
  texts in that language. It applies at the next start.
- `translate-sentence` -- whether a sentence read by the shortcut is
  translated at once, `on` or `off`, written when you move the switch in
  Settings. Without the file it is `on`.
- `login-startup`, `shortcut-generation`, `first-run-download` -- what the
  portal last confirmed for Start at login, the current shortcut IDs, and
  whether the first-run download was declined. Addict writes these itself.

DeepL answers are cached in `~/.cache/addict` (for the Flatpak,
`~/.var/app/io.github.doqhu.Addict/cache/addict`); Settings shows the cache
size and clears it.

### Hyprland

Hyprland's portal can't choose keys, and Hyprland tiles every window, so
both are set in Hyprland's configuration. Addict registers its two shortcuts
under fixed names: `io.github.doqhu.Addict:invoke` (selection or clipboard)
and `io.github.doqhu.Addict:screenshot` (Capture). Settings → Copy Hyprland
lines puts these lines on the clipboard; add them to
`~/.config/hypr/hyprland.lua`, with other keys if you like:

```lua
hl.bind("SUPER + Q", hl.dsp.global("io.github.doqhu.Addict:invoke"), { description = "Addict: translate selection or clipboard" })
hl.bind("SUPER + SHIFT + Q", hl.dsp.global("io.github.doqhu.Addict:screenshot"), { description = "Addict: capture a screen region (OCR)" })
hl.window_rule({ name = "addict", match = { class = "^io\\.github\\.doqhu\\.Addict$" }, float = true, center = true })
```

The rule floats and centres every Addict window at the size it opens with.
`hyprctl globalshortcuts` lists the names Addict registered. Capture needs
`grim` and `slurp`, which the portal runs to choose the area.

## License

Addict is licensed under the [MIT License](LICENSE). The dictionary data and
the OCR software and data it uses have their own licenses and credits, listed
in [CREDITS](CREDITS) and in the app under About → Credits.
The screenshot, `docs/screenshot.png`, shows dictionary data, so it is under
CC BY-SA 4.0 instead (see `REUSE.toml`).

## Use of AI in addict

addict was built with heavy use of generative AI. Below is each part of the
project, with how much of it AI wrote. The figures come from the git history
at commit `f59cf7e` (12 November 2026); `scripts/ai-figures.sh f59cf7e`
reproduces them.

### Code

Almost all of the code was written by AI: Claude (Anthropic's Opus and Sonnet
models), through Claude Code, in 126 commits, and OpenAI's Codex in 7. Over
99% of the lines in the tracked files (generated and license files included)
come from AI-assisted commits. 133 of the project's 139 commits were
AI-assisted; the other six are five merge commits and a release-please
commit. This covers all crates and their tests.

The maintainer chose the features, directed the work and tested the result in
use. The maintainer did not review every line of the AI-written code.

### Documentation

The README, CONTRIBUTING and this disclosure are drafted by AI and edited by
the maintainer. Code comments were written by AI along with the code.

### Packaging, CI and project configuration

- **Flathub manifest:** written by the maintainer, with no AI-generated or
  AI-assisted content. It is separate from the development manifest below.
- **Flathub submission:** the pull request, its description, commit messages
  and replies are written by the maintainer, without AI.
- **Everything else:** the CI workflows, the secret-scan configuration, the
  check and acceptance scripts, the development Flatpak manifest
  (`packaging/flatpak`), its sources script (`scripts/flatpak-sources.sh`),
  the crate license list's configuration (`packaging/licenses`) and script
  (`scripts/crate-licenses.sh`), the figures script (`scripts/ai-figures.sh`),
  the desktop entry and the MetaInfo
  (`data`), the AppImage recipe and the project configuration files
  (`Cargo.toml`, `REUSE.toml`, `.gitignore`) are written by AI under the
  maintainer's direction.

### Artwork

The app icon was made with an image-generation tool. The smaller sizes are
built from it by a script.

### Not counted above

AI was also used for research, discussion and debugging. That use did not add
anything to the repository by itself.
