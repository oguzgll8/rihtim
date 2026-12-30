# Contributing

Issues and pull requests are welcome, in English or Turkish. (Türkçe yazabilirsin.)

- **Bugs:** open an issue with your macOS version, Mac model, Sidepier version and the steps that cause it.
- **Larger changes:** open an issue first, so we can agree on the approach before you write code.

## Working on the code

You need macOS 14 or later and the Command Line Tools (`xcode-select --install`). There is no Xcode project. The app used to be called Rıhtım, so the bundle id, the settings folder and the `RIHTIM_*` test variables still carry that name.

```bash
scripts/check.sh                       # type-check, release and DEV
DEV=1 ARCHS=arm64 scripts/build.sh     # developer build in build-dev.noindex
```

Run a developer build with its own settings, Desktop and Sidepier folders. With `RIHTIM_CONFIG_DIR` alone, dropping something from your real Desktop still moves it to your real `~/Sidepier`:

```bash
T="$PWD/build-dev.noindex/test"; mkdir -p "$T/desktop"
RIHTIM_CONFIG_DIR="$T/config" RIHTIM_TEST_DESKTOP="$T/desktop" RIHTIM_TEST_STORE="$T/store" \
  build-dev.noindex/Sidepier.app/Contents/MacOS/Sidepier
```

## Ground rules

- Every visible string goes through `L("Türkçe", "English")`.
- No new permissions, network requests or dependencies without discussing them in an issue.
- Never delete a user's files. Move them, or use the Trash.
- Keep pull requests to one change, and say how you tested it.
