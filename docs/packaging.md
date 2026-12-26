# Packaging and release artifacts

What a release attaches, what each package carries, and which CI job proves it. Releases themselves are cut by
release-please (AGENTS.md, "Commits and releases"); this page covers what the build and upload jobs produce.

## The command

The CLI ships for five targets, each named `stride-cli-<target>`:

- `linux-x86_64`;
- `linux-arm64`, built with the explicit `roc_target: arm64musl` the workflow passes, since a build left to detect its
  own target picks arm64v1musl and fails; `verify-arm64.yml` re-checks it on dispatch;
- macOS arm64 and Intel;
- `windows-x86_64`, with `.exe`. basic-cli ships an x64win host, and `OsStr.display` decodes the `WindowsU16s` argv arm.

`fail-fast: false` plus a `!cancelled()` upload lets every good target attach when one fails.

## The desktop app

The app ships beside the command as macOS `.app` zips (both arches), a linux tarball and a windows zip. Each package
carries:

- the window binary;
- the `stride` command, byte for byte the same target's CLI asset, because the app jobs package the build job's
  artifact;
- the brand fonts, which the window draws from the copies compiled into it, with their licences, Lucide's licence, the
  CLDR zone table's (Unicode) and the coach panel's emoji's (Twemoji's graphics, CC-BY 4.0, with their attribution and
  the change made to them, `CC-BY-Twemoji.txt`), under exactly `assets/fonts`;
- the splash's mark, the coach panel's emoji atlas and every icon the window draws, the icons Lucide's rendered to white
  PNGs (`img/splash-mark.png`, `img/emoji.png`, `img/weather/*.png`, `img/icons/*.png`). The atlas is every Twemoji
  picture of a single code point at three sizes, built by `tools/emoji-atlas.sh` from the Twemoji release its header
  pins and committed; no build downloads it. It adds its PNG's size to every package and to `~/.stride/img`, and the
  window reads it only when the coach panel first starts (docs/viz.md, the coach panel);
- the coaching plugin of the same release under `plugin/` (the bundle's `Contents/Resources/plugin`): the three plugin
  manifests and every file of `skills/stride/`, the coach's instructions, so the coach in the panel reads the skill that
  matches the window and the command;
- the lift demo library under `demo/` (the bundle's `Contents/Resources/demo`): every exercise of TalktoFit 3D Exercises
  on both of its bodies, with every body, piece of equipment and skin picture, as the project lays them out under
  `data/`, and its two MIT notices, the project's and gym3d's, as `LICENSE.txt` and `LICENSE-gym3d.txt`. It is
  `assets/demo` as committed: the project's files at one pinned commit, written smaller by `src/viz/pack.roc` (poses as
  sixteen-bit quaternions and translations, equipment in sixteen and eight bits, no skin point moved by half a
  millimetre). `tools/demo-library.sh` fetches, writes and checks it; `tools/demo-library-source.sha256` pins the
  commit's files and `tools/demo-library.sha256` the written ones, the skins' PNGs among them. package-viz checks the
  folder before it stages it, checks every archive for every file the manifest names, and has each package's window open
  a clip of it with no screen (`--check-demo`). The launcher passes the folder's full path to the window, which reads it
  in place; nothing is copied into the home, and nothing is downloaded while the app runs;
- a launcher that puts the package's command and its helper first on the window's PATH, so the window's
  `Command("stride")` and `Command("stride-term")` grants run its own release's, seeds `~/.stride/img`, and replaces
  `~/.stride/plugin` with the package's plugin at every launch, removing any file an older release left, for the window
  to hand the coach's agent (docs/viz.md). Every launcher carries the macOS launcher's `step:`-marked steps.

Every package also carries `stride-term`, the coach panel's helper (`term/`, ADR 0027), beside the command, so the
athlete never installs or runs it:

- the bundle's `Contents/MacOS/stride-term` is built by `tools/make-viz-app.sh` for the window's own architecture and
  oldest macOS, read from the window binary's header, with the Zig release `term/build.zig.zon` pins, and keeps the
  signature Zig's linker writes, as the command keeps roc's;
- the tarball's `bin/stride-term` is the `x86_64-linux-gnu` build, which takes the baseline CPU features rather than the
  build machine's;
- the zip's `bin\stride-term.exe` is the `x86_64-windows-gnu` build, likewise for the baseline CPU, and needs nothing
  beyond what Windows ships.

Linux arm64 ships the command alone. The roc-ray release the window names lists hosts for x64mac, arm64mac, x64v1glibc
and x64win, so a window build for arm64musl or arm64glibc stops at roc's "unsupported target", and `install.sh` offers
the app on linux x86_64 only.

### Install steps

The linux and windows packages carry an install step the athlete runs once, which puts the app in the system menu with
its icon and the package's command on the PATH:

- linux `install.sh` writes a desktop entry and the 256 px icon under `~/.local/share`, and links `~/.local/bin/stride`
  when that name is free;
- windows `install.cmd` writes a Start-menu shortcut (required) and a Desktop one (skipped when that folder is missing),
  each carrying `stride.ico` and running `stride-app.bat` through cmd, minimized, and adds the package's `bin` to the
  user's PATH.

`STRIDE_APP_START=0` keeps either from starting the window.

The one-line installers at the repo root, `install.sh` (macOS, linux) and `install.ps1` (windows), install the command
and, when asked, the app, and update both in place. `tools/install-check.sh` and `tools/install-check.ps1` prove them in
fake homes.

## Icons

`img/make-icons.sh` (macOS `sips`) renders every icon from `img/stride-icon.png`, the 512 px master, as the frame alone,
masked at the target size just inside its outer edge and sized to each platform's grid: macOS and linux at 80.5%
(Apple's tile and GNOME's keyline), windows at 87.5% (its 42-of-48 grid). Each transform is stated once in the script.
It renders the splash's mark, `img/splash-mark.png`, from the same master as the S-and-summit alone with every other
pixel transparent, so the mark floats on the splash's clear with no tile edge.

The windows and linux icons and the mark are committed; `tools/make-viz-app.sh` renders the macOS iconset through the
same script at build time. The script pins the hashes in `img/stride-icons.sha256`, and with `--check` fails when an
icon or the mark is not the master's by its transform or carries a light edge fringe.

## What CI proves

`tools/package-viz.sh` builds and proves the linux and windows packages and proves the macOS bundle. A package job fails
when its package lacks or alters the command, a font, image, icon or install step; when its plugin is not the checkout's
byte for byte, holds another file, or names another version than the command's (`check_plugin_dir`); when the macOS or
linux package lacks the helper, or carries one built for another architecture, for another oldest macOS than the
window's, or that does not run there and answer the window's protocol version (`check_helper`); when an icon hash or a
launcher step drifts from the macOS app; when the desktop entry is malformed; when its launcher finds another `stride`,
or on macOS and linux another `stride-term`, before its own, does not seed a fake home, or does not repair a seeded
skill cut short and remove a file no release carries; or when its install step does not register the app or put the
command on the PATH. `tools/install-check.sh local` and `tools/install-check.ps1 local` hold the installed app to the
same helper and plugin checks. The bundle's extra files are resources the launcher reads; only the binaries are signed,
ad hoc, so the plugin leaves every signature `macos verify` checks unchanged.

On every pull request, `.github/workflows/build.yml` runs these jobs, each followed by what it proves:

- `e2e-sync`: `img/make-icons.sh --check`.
- `viz-build-linux`: links the window and builds the command and the e2e harness once, for `viz-link-linux` and
  `viz-shapes`.
- `viz-helper-linux`: builds the helper for `x86_64-linux-gnu` once, for `viz-link-linux` and `viz-shapes`.
- `viz-link-linux`: runs `tools/viz-bus.sh`, packages, seeds and installs the linux app, starts its launcher under Xvfb
  (Mesa's llvmpipe), and fails unless the window comes up, lands its boot load and writes a capture of the form board
  through a `viz_directives` row.
- `viz-shapes`: one job per group of fake athletes: packages the app, builds each athlete and captures its views under
  Xvfb; the group with the beginner also runs `tools/viz-pane.sh` on her home.
- `viz-helper-windows`: builds the helper for `x86_64-windows-gnu` once, for `viz-link-windows`.
- `viz-link-windows`: links the window, packages it with the helper, runs `tools/viz-term-windows.ps1` (the packaged
  window headless with its helper and an npm stand-in agent), `tools/viz-emoji-windows.ps1` (the packaged window and
  helper with a stand-in printing emoji and wide characters through ConPTY: the cells the helper serves, and the panel
  captured through software OpenGL at 150% and 100%, uploaded as `viz-emoji-windows`) and `tools/viz-keys-windows.ps1`
  (the package started from System32, drawn through software OpenGL and driven by real key presses), seeds and installs
  the windows app with both PowerShells.
- `viz-app-macos`: the release's own bundle checks (`macos verify`: the launcher, the window and its signature, the
  command and the helper and, on arm64, their signatures, the graphics-switching key, fonts, images, plugin and launcher
  steps), its seeding proof and its install.
- `install-script`: the one-line installers against a published release.

The hosted macOS runners have no OpenGL context, so no job starts the window there; that is verified on a real machine.
The hosted windows runner has no GPU driver, so the key and emoji checks start the packaged window with Mesa's software
OpenGL laid beside it, which the package does not carry. A packaging defect on any platform, or a linux or windows
window that does not start, therefore fails a pull request rather than a release.

## Workflows

`.github/workflows/build.yml` runs on every pull request and every commit on `main`; `optimised.yml` proves the
`--opt=speed` build a release ships, on every commit on `main` and on a pull request that changes how a release is
built; `release-please.yml` keeps the release PR and, when it merges, tags the release and runs the build and upload
jobs; `manual-release.yml` re-cuts a release on dispatch; `verify-arm64.yml` re-checks the linux-arm64 build on
dispatch. release-please needs the repository setting that lets Actions create and approve pull requests.
