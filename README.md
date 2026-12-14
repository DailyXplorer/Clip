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

Clip skips a copy the source app marks as concealed, transient or auto-generated ([nspasteboard.org](http://nspasteboard.org) conventions): password managers that follow them mark passwords this way, so those never reach the history. A password copied from an app that adds no marker is kept like any other text: delete it with ⌘⌫.

## Uninstall

1. In the Clip menu, turn off "Launch at login", then click "Quit Clip" (power button, in the settings).
2. Delete `/Applications/Clip.app` and the folder `~/Library/Application Support/<bundle identifier>/`.
3. Remove Clip from System Settings > Privacy & Security > Accessibility.

## Design

The look is fixed: no setting changes it. It follows the system's light or dark mode.

- **Components**: Astryx, Meta's design system, through its SwiftUI package in `Vendor/AstryxApple` with its default theme. The Apple package does not ship `IconButton`, `Switch` or `Divider` yet: their equivalents are in `Clip/Theme/Components.swift` and read only the theme's tokens.
- **Typography**: Libre Franklin for titles, Hubot Sans at width 108 for everything else. The theme carries both families, so every Astryx component uses them.
- **Logo**: "Pile", three copies stacked, the newest in front in the accent blue and the older ones fading behind it, the way the history keeps them. The app icon puts it on the dark plate of the sibling apps. In the menu bar it is a single-color template that macOS tints for a light or dark menu bar, drawn on whole points at 18 pt so it stays sharp on 1x screens too.
- **Icons**: Phosphor Icons, including the icons Astryx components draw themselves. The theme maps each Astryx icon name to a Phosphor drawing.
- **Surface**: Liquid Glass from macOS 26 under a 70 % veil of the popover color, which keeps the text readable whatever is behind the menu. Before macOS 26, the popover color alone. The shadow is Astryx's `high` elevation.
- **Size**: the tokens are scaled to 90 % (`AppTheme.scale`), which keeps the menu as dense as before and matches the sibling apps on the same theme.

The theme is defined in `Clip/Theme/AppTheme.swift`.

### Sources

Each part comes from a script, so it can be rebuilt or updated the same way:

- `scripts/vendor-astryx.sh` copies Astryx at the commit it pins. The Apple package is experimental upstream, so the copy is vendored rather than a dependency.
- `scripts/build-fonts.py` builds the font files in `Clip/Fonts` from the variable fonts in `FontSources` (needs `fonttools`). Astryx loads a font by family name and cannot set a variable axis, and Hubot Sans opens condensed and extra light by default, so the script makes static weights at the right width and widens the word space. Hubot Sans reserves the name "Hubot": a modified version must carry another name, so the families are called `Clip Display` and `Clip Text`.
- `scripts/build-app-icon.swift` draws the logo from one geometry into both the app icon (`AppIcon.appiconset`, each size drawn from vectors) and the menu bar icon (`clip-menubar.imageset`, an SVG template). `--preview <file.png>` also writes a sheet with both, at real size and zoomed, on light and dark grounds.
- `scripts/sync-phosphor-icons.py` holds the list of icons. It downloads the Phosphor SVGs (pinned version) into `Clip/Assets.xcassets` and generates `Clip/Theme/PhosphorIcons.swift`. To add an icon, add it to the list and run the script again.

### Check the design

```sh
scripts/capture-menu.sh
```

This builds a Debug copy of Clip under its own name and bundle identifier, with sample history, opens its menu in light and dark mode, and captures the list, the search and the settings into `build/capture/png`. The installed Clip and its history are not touched. The copy has no permissions, so its menu also shows the permission banner. Nothing shows on screen: the copy has no menu bar icon and opens its menu behind the desktop picture, without taking the keyboard, so you can keep working while it runs. The glass is captured over nothing behind it; on screen it takes its tone from what is behind the menu. `MENU_BAR=1 scripts/capture-menu.sh` also captures the icon in the menu bar (`menubar.png`), which follows the menu bar's appearance rather than the app's; the copy's icon then shows in the menu bar for a few seconds. The terminal needs the Screen Recording permission.

## Development

- `make app`: builds in Release into `build/`. The build fails on any warning.
- `make test`: runs all tests. `make test ONLY=testName` runs a test from `HistoryTests`, `ONLY=Suite/testName` a test from another suite. Separate several tests with commas.
- The Xcode project is generated from `project.yml` by XcodeGen on every `make`, and git ignores it. Run `make project` before opening `Clip.xcodeproj`.

## Licenses

Clip is released under the MIT license, in `LICENSE`. It includes [Astryx](https://github.com/meta/astryx) (MIT, in `Vendor/AstryxApple/LICENSE`), [Phosphor](https://phosphoricons.com) icons (MIT), and the [Libre Franklin](https://github.com/googlefonts/Libre-Franklin) and [Hubot Sans](https://github.com/github/hubot-sans) fonts (SIL OFL 1.1). The license texts are in `Licenses/`.
