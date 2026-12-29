<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="resources/Assets.xcassets/FlowerLogo.imageset/logo-dark.svg" />
    <source media="(prefers-color-scheme: light)" srcset="resources/Assets.xcassets/FlowerLogo.imageset/logo-light.svg" />
    <img alt="floweR logo" src="resources/logo.svg" width="164" />
  </picture>
</p>

<p align="center">
  <strong>A native, keyboard-first tiling window manager for macOS</strong><br />
  Built in Swift 6 with hardware-UUID multi-screen recovery, spanned workspaces, ephemeral scratchpads, and a native macOS Settings UI synced live with <code>~/.flower.toml</code>.
</p>

<p align="center">
  <img alt="Platform: macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-132A41?style=flat-square&logo=apple&logoColor=white" />
  <img alt="Swift 6.2" src="https://img.shields.io/badge/Swift-6.2-F56B51?style=flat-square&logo=swift&logoColor=white" />
  <img alt="License: MIT" src="https://img.shields.io/badge/License-MIT-2EA043?style=flat-square" />
</p>

<p align="center">
  <a href="#visual-tour">Visual Tour</a> ·
  <a href="#key-capabilities">Capabilities</a> ·
  <a href="#quick-start">Quick Start</a> ·
  <a href="#configuration">Configuration</a> ·
  <a href="#cli-reference">CLI</a> ·
  <a href="#development">Development</a>
</p>

---

## Visual Tour

### Native macOS Settings — Synced Live with `~/.flower.toml`

Adjust layout, gaps, notices, Dock summoning, and permissions through a native macOS Preferences window without giving up direct TOML editing. Every UI change updates your config file safely while preserving comments and custom rules.

<p align="center">
  <img src="docs/assets/screenshots/settings-window.png" alt="floweR native macOS Settings window" width="760" />
</p>

### Compact Menu Bar Popup & Floating Accessibility Guide

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/assets/screenshots/menubar-popup.png" alt="floweR compact menu bar popup" width="320" /><br />
      <sub><strong>Compact Menu Bar Popup</strong> — Switch workspaces, toggle <em>All screens</em> spanning, swap displays, or jump into Settings (<code>⌘,</code>) and <code>~/.flower.toml</code> (<code>⌘⇧,</code>).</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/assets/screenshots/guided-setup.png" alt="floweR floating Accessibility setup guide" width="340" /><br />
      <sub><strong>Floating Setup Guide</strong> — Stays visible alongside System Settings with a live toggle preview and automatic activation the moment permission is granted.</sub>
    </td>
  </tr>
</table>

---

## Key Capabilities

| Area | What `floweR` gives you |
| --- | --- |
| **Tree-Based Tiling** | Horizontal/vertical tiles, accordion containers, floating & fullscreen windows, proportional scaling across display resolutions, and minimum-size protection so tiles stay readable. |
| **Physical Multi-Screen Intelligence** | Identifies monitors by CoreGraphics hardware UUID (not coordinates), automatically restores workspace-to-display layouts when displays reconnect, cleanly swaps workspaces across monitors, and supports **All screens** spanning from the menu bar header. |
| **Ephemeral Scratchpad Peeks** | Summon any app (`scratchpad WhatsApp`, `scratchpad "QuickTime Player"`) as a centered floating overlay on your current workspace; clicking back into your workspace or switching workspaces automatically returns it to its original workspace or minimized state. |
| **Dock / `⌘Tab` Summoning** | Configure `summon-on-activate-apps` (e.g., `com.apple.finder`) so activating an app from the Dock, Spotlight, or `⌘Tab` brings its window straight to your active workspace. |
| **Floating Window UX** | Surfaces occluded floating windows and dialogs in a draggable, magnetic glass pill (horizontal or vertical) and supports `focus-floating` cycling. |
| **Adaptive Placement & Scenes** | Learns preferred workspaces without crowding screens, floats utility dialogs automatically, and lets you save/apply layouts with `scene`, `drawer`, and `undo-layout`. |
| **Dual Control: UI + Code** | Full native Settings window (`⌘,`) + direct `~/.flower.toml` editing (`⌘⇧,`) + full `flower` CLI over a local Unix socket. |

---

## Quick Start

### 1. Install

```bash
brew install --cask forless01/tap/flower
```

> [!NOTE]
> `floweR` is not notarized by Apple. The cask removes the quarantine attribute, so review the source and the release before you install it.

floweR tells you when there is a new version. To install it, press **Update & Restart** in Settings.

**Or build it locally.** Requires **macOS 14+** and **Xcode / Swift 6.2**.

```bash
git clone https://github.com/ForLess01/floweR.git
cd floweR

# Builds Release binaries, signs floweR.app (preserving macOS Accessibility grants),
# installs /Applications/floweR.app + ~/.local/bin/flower, and launches the app.
./script/install-local.sh 1.0.5 --install
```

### 2. Grant Accessibility Permission

On first launch, `floweR` opens a floating **Set up floweR** guide beside System Settings:

1. Click **Open Accessibility Settings** to jump straight to **System Settings → Privacy & Security → Accessibility**.
2. Enable **floweR** in the list.
3. `floweR` detects the grant automatically and starts immediately — no restart required.

### 3. Configure via UI or TOML

- Press **`⌘,`** (or click the gear icon in the menu bar popup) to open the **Settings** window.
- Press **`⌘⇧,`** (or click **Edit Config File**) to edit `~/.flower.toml` directly in your editor.

---

## Configuration

`floweR` reads its TOML configuration from:
- `~/.flower.toml` (primary), or
- `${XDG_CONFIG_HOME:-~/.config}/flower/flower.toml`

```toml
config-version = 2

start-at-login = true
auto-reload-config = true
avoid-crowded-workspaces = true
float-windows-without-fullscreen-button = true

# Bring these apps to your current workspace on Dock / Cmd+Tab activation
summon-on-activate-apps = ['com.apple.finder']

# Workspace switch notices & hidden floating-windows pill
show-workspace-notice = true
notice-position = 'top-center'
show-floating-windows-indicator = true
floating-windows-indicator-orientation = 'horizontal'

[gaps]
    inner.horizontal = 8
    inner.vertical = 8
    outer.left = 8
    outer.bottom = 8
    outer.top = 8
    outer.right = 8

[mode.main.binding]
    alt-h = 'focus left'
    alt-j = 'focus down'
    alt-k = 'focus up'
    alt-l = 'focus right'

    alt-1 = 'workspace 1'
    alt-2 = 'workspace 2'
    alt-tab = 'workspace-back-and-forth'
    alt-shift-tab = 'move-workspace-to-monitor --wrap-around next'

    # Ephemeral scratchpad peeks (auto-return when unfocused)
    alt-w = 'scratchpad WhatsApp'
    alt-q = 'scratchpad "QuickTime Player"'
```

See [`docs/config-examples/default-config.toml`](docs/config-examples/default-config.toml) for the complete default configuration and [`docs/guide.adoc`](docs/guide.adoc) for the in-depth reference.

---

## CLI Reference

Control every aspect of `floweR` from scripts or keybindings using the `flower` CLI:

| Command | Description |
| --- | --- |
| `flower workspace <name>` | Switch focus to a workspace |
| `flower scratchpad <app>` | Peek an app temporarily on the current workspace with auto-return |
| `flower move-workspace-to-monitor --wrap-around next` | Swap or move the current workspace to the next display |
| `flower focus-floating` | Cycle through floating windows on the current workspace |
| `flower scene save <name>` / `flower scene apply <name>` | Save and restore named window arrangements |
| `flower drawer set\|toggle\|clear` | Pin a floating window as a quick toggleable drawer |
| `flower undo-layout` | Revert the most recent layout change |
| `flower reload-config` | Reload `~/.flower.toml` live |
| `flower list-windows --all` | Inspect all tracked windows, apps, and workspaces |

Full command documentation is available in [`docs/commands.adoc`](docs/commands.adoc).

---

## Development

```bash
# Run the full test suite (sequential to avoid AppKit panel race across test suites)
swift test --no-parallel

# Verify strict Release compilation (warnings treated as errors)
swift build -c release -Xswiftc -warnings-as-errors

# Build & install a local signed Release bundle
./script/install-local.sh 1.0.5 --install
```

> **Tip on macOS Accessibility grants:** `script/install-local.sh` reuses your local signing identity (`flower-codesign-certificate` when present in Keychain) so local reinstalls keep macOS Accessibility permissions intact without re-toggling.

---

## License

floweR is based on [AeroSpace](https://github.com/nikitabobko/AeroSpace) by Nikita Bobko.

Licensed under the [MIT License](LICENSE.txt).
