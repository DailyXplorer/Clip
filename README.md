# Clip

Clipboard history in the macOS menu bar. Clip keeps the latest texts, images and files you copied, and pastes any of them back into the app you were in with one click.

## Requirements

- macOS 14 Sonoma or later.
- Xcode and an Apple Development certificate.
- Your signing team and bundle identifier in `Config/Local.xcconfig`, which git ignores: copy `Config/Local.xcconfig.example` and fill it in. Keep the same bundle identifier from one install to the next, since macOS ties Clip's permissions and data folder to it.
- XcodeGen: `brew install xcodegen`.

## Install or update

In the project folder:

```sh
make install
```

This builds Clip in Release, replaces `/Applications/Clip.app`, then relaunches Clip. If Clip is running, it is quit first.

## First launch

The Clip icon appears in the menu bar. Clip has no Dock icon.

1. Open the Clip menu. If an orange banner asks for permission to **paste**, click "Open Settings", then turn on Clip in System Settings > Privacy & Security > Accessibility. Without it, a click copies the item without pasting it: you press ⌘V yourself.
2. If a banner asks for permission to **read the clipboard** (macOS 15.4 and later), click "Open Settings", then choose "Always Allow" for Clip. Without it, the history stays empty.
3. The first time you paste a file stored in Documents, Desktop or Downloads, macOS asks for access to that folder. Accept, or the file is not pasted.

## Usage

- **Open or close**: click the icon. The menu also closes when another app comes to the front.
- **Paste**: click an item. Text is pasted without formatting. The item moves to the top.
- **Search**: just type, and the search field appears. Search ignores case and accents, and covers texts and file names. Esc clears the search, a second Esc closes the menu.
- **Delete an item**: hover over it, then press ⌘⌫. If it is still on the clipboard, it is removed from there too.
- **Clear all** (trash can, "Clear all"): on the first click, the trash can turns red for 3 seconds ("Click again to clear all"). Second click: the history, its files on disk and the clipboard are emptied.
- **Settings** (gear, "Settings"): number of items kept ("Items kept", 5 to 100, 20 by default), "Launch at login", and "Quit Clip" (power button).

Each row shows the icon of the app the copy came from. A text that is only a color code (`#RGB`, `#RGBA`, `#RRGGBB` or `#RRGGBBAA`) shows a swatch of that color.

## Data

Everything lives in `~/Library/Application Support/<bundle identifier>/`:

- `history.json`: the list, with the texts and the file paths.
- `data/`: images and other contents, one folder per item.
- `unreadable-<date>/`, only if `history.json` could not be read in full (damaged file, or written by a newer version): Clip moves the old file there, along with the contents only it listed, and never deletes them. It keeps the items it could read. "Clear all" deletes this folder too.

This folder is excluded from Time Machine backups made since Clip started setting this exclusion: they do not contain the history, and restoring from one of them does not bring it back. Backups made before that keep the history from that time, even after "Clear all".

For a copied file, Clip keeps only its path. If the file is moved or deleted, pasting it gives nothing. Clip sends nothing over the network and writes no copied content to the logs.

## Uninstall

1. In the Clip menu, turn off "Launch at login", then click "Quit Clip" (power button, in the settings).
2. Delete `/Applications/Clip.app` and the folder `~/Library/Application Support/<bundle identifier>/`.
3. Remove Clip from System Settings > Privacy & Security > Accessibility.

## Development

- `make app`: builds in Release into `build/`. The build fails on any warning.
- `make test`: runs all tests. `make test ONLY=testName` runs a test from `HistoryTests`, `ONLY=Suite/testName` a test from another suite. Separate several tests with commas.
- The Xcode project is generated from `project.yml` by XcodeGen on every `make`, and git ignores it. Run `make project` before opening `Clip.xcodeproj`.

## Licenses

[Phosphor](https://phosphoricons.com) icons (MIT) and the DM Sans font (SIL OFL 1.1). The license texts are in `Licenses/`.
