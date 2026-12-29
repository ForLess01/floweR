<p align="center">
  <img src="resources/logo.svg" alt="floweR logo" width="180" />
</p>

<h1 align="center">floweR</h1>

<p align="center">
  A fast, keyboard-first tiling window manager for macOS with adaptive placement, multi-screen topology recovery, spanned workspaces, and ephemeral scratchpads.
</p>

---

## Key Features

- **Tree-based tiling & layouts** — Horizontal/vertical tiles, accordion containers, floating windows, fullscreen, proportional tile scaling across display resolutions, and minimum-size fit protection so windows never overlap unintentionally.
- **Physical multi-screen intelligence** — Identifies displays by CoreGraphics hardware UUID (not coordinates), automatically restores workspace-to-display assignments and visible workspaces on monitor disconnect/reconnect, swaps workspaces cleanly across displays, and lets you span a workspace across all connected screens from the menu bar popup.
- **Adaptive window placement** — Learns app-to-workspace habits without crowding screens, keeps fixed-size/dialog windows floating cleanly, and restores your full arrangement and monitor topology across restarts.
- **Floating window UX** — Surfaces occluded floating windows in a compact glass pill, supports `focus-floating` cycling, `summon-on-activate-apps` for Dock/Cmd+Tab summoning, and ephemeral `scratchpad <app>` peeks that automatically return to their original workspace or minimized state.
- **Compact menu bar popup & live config** — Switch workspaces, toggle multi-screen spanning or swap displays, adjust settings safely via `ConfigEditor`, and control everything from the `flower` CLI.

## Configuration

`floweR` reads your TOML configuration from:
- `~/.flower.toml`, or
- `${XDG_CONFIG_HOME:-~/.config}/flower/flower.toml`

See [`docs/config-examples/default-config.toml`](docs/config-examples/default-config.toml) for all available options and keybindings.

## Local Build & Install

```bash
# Run the full test suite
swift test

# Build, sign (preserving macOS Accessibility permission), and install /Applications/floweR.app + ~/.local/bin/flower
script/install-local.sh 1.0.0-local --install
```

## License

Licensed under the [MIT License](LICENSE.txt).
