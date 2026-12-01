# changelog/

Headroom follows the house changelog standard:
[standards/changelog.md](https://github.com/michellzappa/factory/blob/main/standards/changelog.md)
in michellzappa/factory. Read it before you write an update. This file keeps
only what is different here.

- **One file per visible change** in `updates/`, written in the same commit as
  the change. `node vendor/factory/changelog.mjs --check` tells you if it is
  well formed.
- **Platforms here:** `mac`, `ios`, `ipad`, `watch`, `firmware` (the desk
  board). The host (`host/`) runs on the Mac, so a host change is `mac`, plus
  every other surface where a person sees the difference. A widget change is
  the platform the widget shows on.
- **Never edit `CHANGELOG.md`.** `node scripts/changelog.mjs` writes it from the
  stamped updates and the frozen history in `legacy.md` (every version up to
  2.4.0, kept verbatim). CI and the release gate fail when it differs. The Mac
  and iPhone apps bundle it for Settings › About › Changelog, and
  `ios/HeadroomMobile/Changelog.swift` parses its `## <version> — <date>` and
  `### Added/Changed/Fixed/Removed` shape.
- **Updates without a version are the next release.** They are not in
  `CHANGELOG.md` until the bump. `node vendor/factory/changelog.mjs --notes next`
  shows them.
- **The bump** (MZ's job unless MZ asks, see AGENTS.md "Versioning"):
  `./scripts/bump-version.sh X.Y.Z` writes `host/VERSION`, stamps the waiting
  updates, regenerates `CHANGELOG.md` and stages the bump commit. It refuses a
  version with no waiting update.
- **Release notes** come from `scripts/changelog-section.sh`: the tool's
  `--notes <version>` for a version after 2.4.0, `legacy.md` for older ones.
  The Release workflow uses it for the gate, the GitHub Release body and the
  Sparkle notes. App Store What's New:
  `node vendor/factory/changelog.mjs --notes next --plain` before the bump, or
  `./scripts/changelog-section.sh X.Y.Z` after.
- **No pull requests here**, so the coverage gate (`--require`) runs in the
  `.githooks/pre-push` hook and in CI on each push to `main`. Turn the hook on
  once per clone: `git config core.hooksPath .githooks`. A commit that nobody
  sees says `Changelog: none` in its message.
- `appPaths` in `config.json` lists the code a person sees: `macos/`, `host/`,
  `ios/`, `watch/`, `widget/`, `Shared/`, `firmware/`. Tests, `host/VERSION`
  and docs inside those folders are ignored. `scripts/`, `docs/`, `telemetry/`
  and CI are not app code.
