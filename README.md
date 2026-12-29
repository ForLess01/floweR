<p align="center">
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/assets/cover.png">
    <img src="docs/assets/cover.gif" alt="floweR. Every window in its place. Keyboard-first tiling window manager for macOS." width="100%">
  </picture>
</p>

<p align="center">
  <a href="https://github.com/ForLess01/floweR/releases/latest"><img src="https://img.shields.io/github/v/release/ForLess01/floweR?label=release&color=F56B51&labelColor=132A41" alt="Latest release"></a>
  <a href="https://github.com/ForLess01/floweR/actions/workflows/build.yml"><img src="https://img.shields.io/github/actions/workflow/status/ForLess01/floweR/build.yml?branch=main&label=build&labelColor=132A41" alt="Build"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-F56B51?labelColor=132A41" alt="macOS 13 or later">
  <img src="https://img.shields.io/badge/Apple%20Silicon%20%C2%B7%20Intel-universal-F56B51?labelColor=132A41" alt="Apple Silicon and Intel">
  <a href="LICENSE.txt"><img src="https://img.shields.io/badge/license-MIT-F56B51?labelColor=132A41" alt="MIT license"></a>
</p>

# floweR

floweR arranges the windows of your Mac so you don't have to.
Open an app and it takes its place next to the others. Focus, move and resize windows from the keyboard,
spread them over as many workspaces as you need, and find everything where you left it.

[Install](#install) · [First steps](#first-steps) · [What it does](#what-it-does) · [Settings](#settings) · [Commands](#commands) · [Problems](#when-something-fails) · [Contributing](#contributing)

<p align="center">
  <img src="docs/assets/tiling.gif" alt="Three windows open side by side, and the keyboard focuses, moves, resizes and joins them" width="85%">
</p>

- **Keyboard first.** Every action is a command that you can bind to a key. The mouse works too.
- **Made for several displays.** It knows each display, and puts everything back when you reconnect one.
- **It learns.** Move an app to a workspace twice, and it opens there from then on.
- **Settings or code.** Change it in a native window or in one text file. Both stay in sync.
- **Private, free and open source.** No account and no telemetry. It only goes online to look for updates.

## Install

You need **macOS 13 or later**. It runs on Apple Silicon and Intel.

### With Homebrew

```bash
brew install --cask forless01/tap/flower
```

This installs the app and the `flower` command, with its manual pages and shell completion.

### By hand

1. Download `floweR-vX.Y.Z.zip` from the [latest release](https://github.com/ForLess01/floweR/releases/latest) and unzip it.
2. Move **floweR** to the Applications folder, and `bin/flower` to a folder in your `PATH` if you want the command.
3. Open it. The first time, macOS will say that it cannot verify the app: go to
   **System Settings → Privacy & Security** and choose **Open Anyway**.

> [!IMPORTANT]
> floweR is signed but **not notarized** by Apple, which requires a paid developer account. That is why
> macOS warns about it when you install it by hand. The Homebrew cask removes the quarantine mark, so it
> opens without the warning. Do not turn Gatekeeper off for the whole Mac.

To build it yourself, see the [development guide](dev-docs/development.md).

## First steps

1. **Open floweR.** It lives in the menu bar and has no Dock icon.
2. **Allow Accessibility.** macOS requires it to move windows. The setup guide takes you to the right place,
   and floweR starts as soon as you turn it on.
3. **Open two or three apps** and try these keys. **⌥** is the Option key.

| Shortcut | What it does |
| --- | --- |
| **⌥ H J K L** | Focus the window to the left, below, above or to the right |
| **⌥⇧ H J K L** | Move the window in that direction |
| **⌥ -** and **⌥ =** | Make the window smaller or bigger |
| **⌥ /** | Tiles, horizontal or vertical |
| **⌥ ,** | Accordion, horizontal or vertical |
| **⌥ 1**…**9**, **⌥ A**…**Z** | Go to that workspace |
| **⌥⇧ 1**…**9**, **⌥⇧ A**…**Z** | Send the window to that workspace |
| **⌥ Tab** | Go back to the previous workspace |
| **⌥⇧ Tab** | Move the workspace to the next display |
| **⌥⇧ ;** | Service mode, for less common actions. **Esc** reloads the config and leaves it |

These are the defaults. All of them can change in [the config](#the-config-file). The letters H, J, K and L
are already taken by focus, so they aren't workspaces.

<details>
<summary><strong>Keys of the service mode</strong></summary>

Press **⌥⇧ ;** and then:

| Key | What it does |
| --- | --- |
| **⌥⇧ H J K L** | Join the window with its neighbor, in the same column or row |
| **F** | Float the window, or tile it again |
| **R** | Reset the layout of the workspace |
| **Backspace** | Close every window of the workspace but the current one |
| **Esc** | Reload the config and leave the mode |

</details>

## What it does

### Tiles and accordions

<p align="center">
  <img src="docs/assets/layouts.gif" alt="The same three windows as columns, as rows and as an accordion" width="85%">
</p>

**Tiles** share the screen. An **accordion** gives almost all of it to one window and shows the edge of the
others. Combine them: a column can hold an accordion next to a big editor.

floweR also takes care of the details:

- A new window never makes a tile too small to read. It splits a bigger one, or opens on a workspace with room.
- An app that refuses to shrink gets the room that it needs, and the other tiles adapt.
- Dialogs, settings panes and windows of a fixed size float by themselves.

### Workspaces

<p align="center">
  <img src="docs/assets/workspaces.gif" alt="Switching between three workspaces, and sending a window from one to another" width="85%">
</p>

They change at once, without the animation of macOS Spaces, and you can have one for each letter and number.
A short notice shows the name of the workspace and its apps.

### Several displays

<p align="center">
  <img src="docs/assets/monitors.gif" alt="A window is dragged to the other display, both displays swap their workspaces, and a display is unplugged and connected again" width="85%">
</p>

Each display shows its own workspace. Drag a window to another display or send it with a key, swap what two
displays show, or tie a workspace to one of them. When you unplug a display and connect it again, its workspaces
return. Turn on **All screens** in the menu to spread one workspace over every display.

### Peek an app

<p align="center">
  <img src="docs/assets/scratchpad.gif" alt="Messages appears over the current workspace and goes away with the same key or with a click on the work" width="85%">
</p>

Answer a message without leaving what you are doing. `scratchpad` brings any app over your workspace, and it
returns to its place with the same key, or when you go back to your work.

```toml
alt-w = 'scratchpad Messages'
```

### Bring an app from the Dock

<p align="center">
  <img src="docs/assets/summon.gif" alt="A click on Finder in the Dock brings its window to the current workspace" width="85%">
</p>

Click an app in the Dock, or use ⌘Tab or Spotlight, and its window comes to you instead of taking you to it.
Choose the apps in **Settings → Apps & Shortcuts**.

### Never lose a floating window

<p align="center">
  <img src="docs/assets/pill.gif" alt="A small pill shows the covered calculator. It can be dragged, snaps back to its place, and has a vertical version" width="85%">
</p>

When something covers a floating window or an alert, a small pill shows it. Click it to bring the window to the
front. Drag the pill out of the way, or use the vertical one at the side of the screen.

### It learns your habits

<p align="center">
  <img src="docs/assets/placement.gif" alt="After moving Calendar to workspace 3 twice, a notice says that it now opens there" width="85%">
</p>

floweR notices where you keep each app and opens it there. It tells you when it learns something, new habits
replace old ones, and `placement forget-last` takes the last one back. The rules that you write always win.

### Scenes and undo

<p align="center">
  <img src="docs/assets/scenes.gif" alt="A saved scene returns three windows to their places, and undo takes it back" width="85%">
</p>

Save an arrangement with `scene save Development` and return to it whenever you want. `undo-layout` takes back
up to 20 changes: moves, resizes, layouts and scenes.

### And also

| You want to… | Use |
| --- | --- |
| Find your windows where they were after a restart | Nothing: floweR remembers workspaces, layouts and sizes |
| Keep one utility window at hand on every workspace | `drawer set` and `drawer toggle` |
| Go through the floating windows | `focus-floating` |
| Focus the window under the mouse | **Focus follows mouse**, in Settings |
| Decide where an app opens, or that it floats | `on-window-detected` rules |
| Run something when the focus or the workspace changes | `on-focus-changed` and `exec-on-workspace-change` |
| Use different keys for different tasks | [Binding modes](docs/guide.adoc#binding-modes) |
| Type in Dvorak or Colemak | `key-mapping.preset` |
| Show the workspaces in SketchyBar, or add colored borders | [Goodies](docs/goodies.adoc) |
| Come from i3 | [A config with the keys of i3](docs/config-examples/i3-like-config-example.toml) |

## Settings

<p align="center">
  <img src="docs/assets/settings.png" alt="The General page of the Settings window, with startup, updates and menu bar options" width="85%">
</p>

Open them with the gear in the menu. Each change is written to your config file, and your comments and
your own rules stay as they are.

<p align="center">
  <img src="docs/assets/menu.png" alt="The menu lists the workspaces with their apps, and the setup guide helps with the Accessibility permission" width="85%">
</p>

The menu shows every workspace with its apps, and takes you to any of them. The menu bar item has six styles,
from plain text to squares with app icons.

### The config file

Everything is in `~/.flower.toml`, or in `~/.config/flower/flower.toml` if you prefer. **Edit Config File** in
Settings creates it for you with the default options. A small example:

```toml
config-version = 2
start-at-login = true
auto-reload-config = true

# Finder comes to your workspace when you click it in the Dock
summon-on-activate-apps = ['com.apple.finder']

# Workspace 1 on the main display, and workspace 2 on the other one
workspace-to-monitor-force-assignment = { 1 = 'main', 2 = 'secondary' }

# System Settings always floats
on-window-detected = [
    { if.app-id = 'com.apple.systempreferences', run = 'layout floating' },
]

[gaps]
    inner.horizontal = 8
    inner.vertical = 8
    outer.left = 8
    outer.bottom = 8
    outer.top = 8
    outer.right = 8

[mode.main.binding]
    alt-h = 'focus left'
    alt-l = 'focus right'
    alt-1 = 'workspace 1'
    alt-2 = 'workspace 2'
    alt-w = 'scratchpad Messages'
    ctrl-alt-u = 'undo-layout'
    ctrl-alt-e = 'scene apply Development'
```

Your file replaces the default shortcuts, so start from the
[complete default config](docs/config-examples/default-config.toml) and change what you need.
The [guide](docs/guide.adoc) explains every option.

## Commands

Everything that floweR does is a command. Bind it to a key, or run it in a terminal or a script with `flower`:

```bash
flower workspace 2
flower list-windows --all
flower subscribe --all    # events as JSON lines, for your own scripts
```

<details>
<summary><strong>All the commands</strong></summary>

#### Windows

| Command | What it does |
| --- | --- |
| `focus` | Focuses a window by direction, by order or by id |
| `focus-back-and-forth` | Returns to the window that you used before |
| `focus-floating` | Goes through the floating windows and returns to the tiles |
| `move` | Moves the window in a direction |
| `swap` | Swaps the window with another one |
| `resize` | Resizes the window |
| `fullscreen` | Fills the workspace with the window |
| `close`, `close-all-windows-but-current` | Closes the window, or all the others |
| `macos-native-fullscreen`, `macos-native-minimize` | Uses the full screen of macOS, or minimizes the window |

#### Layout

| Command | What it does |
| --- | --- |
| `layout` | Changes between tiles, accordion, horizontal, vertical, tiling and floating |
| `join-with` | Puts the window and its neighbor in the same container |
| `split` | Splits the window, as in i3. `join-with` is usually better |
| `balance-sizes` | Gives every window the same size |
| `flatten-workspace-tree` | Removes the nested containers of the workspace |
| `undo-layout` | Takes back the last layout change |

#### Workspaces and displays

| Command | What it does |
| --- | --- |
| `workspace` | Goes to a workspace |
| `workspace-back-and-forth` | Goes back to the previous workspace |
| `summon-workspace` | Brings a workspace to the current display |
| `move-node-to-workspace` | Sends the window to a workspace |
| `move-node-to-monitor` | Sends the window to a display |
| `move-workspace-to-monitor` | Moves the workspace to a display |
| `focus-monitor` | Focuses a display |

#### Workflow

| Command | What it does |
| --- | --- |
| `scratchpad` | Peeks an app over the current workspace |
| `drawer` | Shows or hides one floating window from any workspace |
| `scene` | Saves, applies, lists and deletes window arrangements |
| `placement` | Lists, forgets and exports what floweR learned about your apps |

#### Shortcuts, config and the system

| Command | What it does |
| --- | --- |
| `mode` | Changes the binding mode |
| `trigger-binding` | Runs a shortcut as if you pressed it |
| `config`, `reload-config` | Reads the config, or loads it again |
| `run-callback` | Runs the callbacks of the config |
| `enable` | Turns window management on or off |
| `exec-and-forget` | Runs a shell command |
| `move-mouse` | Moves the mouse to a window or a display |
| `volume` | Changes the volume |

#### Scripts

| Command | What it does |
| --- | --- |
| `list-windows`, `list-workspaces`, `list-monitors`, `list-apps`, `list-modes` | Lists what floweR sees, as text or JSON |
| `list-exec-env-vars` | Lists the variables that your scripts receive |
| `subscribe` | Prints events as they happen |
| `eval` | Runs several commands at once |
| `echo`, `test`, `test-not`, `true`, `false` | Conditions and output for your bindings |
| `debug-windows` | Records what an app reports, for a bug report |

</details>

Every command has its page in the [command reference](docs/commands.adoc), and in your terminal: `man flower-focus`.

## When something fails

| What happens | What to do |
| --- | --- |
| No window moves | Check **Settings → Permissions**. If floweR is already on in Accessibility, turn it off and on again |
| A window should float, or should not | Press **⌥⇧ ;** and then **F**, or add an [`on-window-detected`](docs/guide.adoc#on-window-detected-callback) rule |
| A new window opened on another workspace | Yours was full. Turn off **Avoid crowded workspaces** in Settings → Layout to change it |
| An app opens where you don't want it | `flower placement forget Calendar`, with the name of your app |
| A shortcut no longer writes a special character | **⌥** writes characters such as `ñ` or `@` in some keyboards. Remove that key from your config |
| The mouse jumps to another display | Remove `on-focused-monitor-changed` from your config |
| You want a rest from it | Pause it in the menu, or run `flower enable toggle` |

If it keeps failing, [open an issue](https://github.com/ForLess01/floweR/issues/new/choose) with your config and
your versions of floweR and macOS. For a problem with the windows of an app, add what `flower debug-windows` prints.

## Update or uninstall

floweR looks for a new version when it starts and once a day, and tells you. **Update & Restart** in Settings
downloads it, checks its signature, and keeps a copy of the version that you had. With Homebrew:

```bash
brew update && brew upgrade --cask forless01/tap/flower
```

To remove it:

```bash
brew uninstall --cask flower
```

Your config and the copies of older versions stay in `~/.flower.toml` and `~/Library/Application Support/floweR`.

## Contributing

Bug reports, ideas and pull requests are welcome. Start with the [contributing guide](CONTRIBUTING.md).

| Looking for… | Start here |
| --- | --- |
| Every option, with examples | [Guide](docs/guide.adoc) |
| Every command | [Command reference](docs/commands.adoc) |
| Recipes and other apps that work well with floweR | [Goodies](docs/goodies.adoc) |
| Talking to floweR from your own program | [Socket protocol](docs/guide.adoc#socket-protocol) |
| Building, tests and releases | [Development guide](dev-docs/development.md) |
| The images of this page | [Asset guide](docs/assets/README.md) |

## License

floweR is available under the [MIT License](LICENSE.txt). It is based on
[AeroSpace](https://github.com/nikitabobko/AeroSpace), by Nikita Bobko.
