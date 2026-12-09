<p align="center">
  <img src="Assets/AppIcon.png" alt="SideTerm Logo" width="128" height="128" />
</p>

<h1 align="center">SideTerm</h1>

<p align="center">
  A native macOS floating frosted-glass terminal emulator that docks to the left or right edge of your active screen and slides in/out smoothly on demand.
</p>

---

## Features

- **Smooth Edge-Docked Drawer**: Floating, borderless `NSPanel` with `12px` rounded corners, `8px` floating outer margin, and CoreAnimation slide-in (`0.18s` ease-out) / slide-out (`0.10s–0.15s` ease-in) transitions that snap strictly to `visibleFrame` (never overlapping the menu bar or Dock) on whichever display holds your cursor.
- **Hover-to-Peek & Instant Mouse-Leave Auto-Hide**: Rest your cursor against the docked screen edge for `250ms` to slide SideTerm open, and move your cursor off the panel to slide it away automatically when unpinned (with an `80ms` anti-flicker grace buffer).
- **1-Click Pinning & Clean Focus Return**: Pin the panel from the header bar or menu bar to keep it open across focus changes; when hidden, focus returns cleanly to your previously active macOS app.
- **Multi-Tab & Split-Pane Shells**: Full login shell (`$SHELL -l`, default `/bin/zsh`) via [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) with GPU-accelerated rendering, multi-tab pills, recursive side-by-side (`⌘D`) and top/bottom (`⇧⌘D`) split panes, and fresh login shells starting cleanly in `~`.
- **11 Curated Color Themes + Custom Colors & Gradients**:
  - **Vibrant**: *Synthwave '84*, *Cyber Mint*, *Sunset Ember*, *Bioluminescent*, *Sakura Neon*, *Acid Lime*
  - **Classic**: *Ghostty Dark*, *Tokyo Night*, *Catppuccin*, *Dracula*, *Nord*
  - **Custom Background Colors & Light-Mode Auto-Contrast**: Pick any color (including White, Sky Blue, Mint Green, Coral Red, etc.) via the native macOS `ColorPicker` or 1-click swatches — SideTerm automatically adapts terminal ink, ANSI colors, header icons, and frosted glass appearance based on luminance.
  - **Multi-Stop Gradients & Blur Styles**: *Aurora*, *Sunset Dusk*, *Neon Cyber*, *Ocean Glow*, *Cotton Candy*, and *Peach Frost*, paired with selectable macOS vibrancy materials (`HUD Glass`, `Soft Frost`, `Sidebar Blur`, `Clear Popover`).
- **Command Palette & Quick Snippets (`⌘K`)**: Spotlight-style fuzzy launcher to run saved shell snippets, add/delete custom commands, trigger actions, or switch themes live.
- **In-Terminal Search (`⌘F`)**: Native floating find bar with scrollback search, match highlighting, and match counts (`⌘G` / `⇧⌘G`).
- **Finder Drag-and-Drop & Clickable URLs**: Drag files or folders from Finder directly into SideTerm to insert shell-escaped paths, and `⌘+Click` URLs to open them.
- **Live Edge-Drag Resizing**: Drag the 4px inner edge (`300px–900px`) with smooth real-time `SIGWINCH` terminal reflow and persistent width.
- **Universal AI Integration (MCP + HTTP API)**: Opt-in localhost MCP server (`http://127.0.0.1:47821/mcp`), zero-dependency stdio MCP bridge (`SideTerm --mcp`), and REST API so **any** AI client (Claude Desktop, Claude Code, Cursor, Windsurf, Zed, Codex, Antigravity, or custom scripts) can read live terminal output, run commands visibly, manage tabs/splits, and toggle the drawer — off by default, protected by a 256-bit macOS Keychain Bearer token, strict localhost/origin checks, and per-command approval.
- **One-Click In-App Updates**: Checks GitHub (`main`) automatically or on demand and rebuilds, swaps, and relaunches `SideTerm.app` directly from Settings (`⌘,`), the menu bar, header badge, or Command Palette (`⌘K`).
- **Native macOS Integration**: Custom app icon in both the Dock and top menu bar, configurable global hotkey via [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts), native **Start SideTerm at Login** (`SMAppService`), and no App Sandbox so Homebrew, SSH, and CLI tools work out of the box.

---

## Requirements

- macOS 13.0 (Ventura) or later
- Xcode / Swift 5.9+ command-line tools (`xcode-select --install`)

---

## Installation

### One-Command Install to `/Applications` (Recommended)

```bash
git clone https://github.com/arbonomous/SideTerm.git
cd SideTerm
./install.sh
```

This compiles the release `.app` bundle with multi-resolution `AppIcon.icns`, installs it to `/Applications/SideTerm.app`, and launches it. You can then enable **Start SideTerm at Login** in Settings (`⌘,`). Once installed, future updates can be installed directly inside the app via **Check for Updates… / Update & Relaunch**.

### Build & Run Locally

```bash
swift build
./build.sh --run
```

---

## Connecting Any AI (MCP / HTTP API)

The local MCP / HTTP API server is **off by default**. To enable it, open **Settings (`⌘,`) → AI Integration (MCP / API)**, toggle **Enable Local MCP & HTTP API Server** on, and click **Copy MCP Config (Any AI)**, then paste into your AI client's MCP configuration (Claude Desktop, Claude Code, Cursor, Windsurf, Zed, Codex, etc.):

```json
{
  "mcpServers": {
    "sideterm": {
      "command": "/Applications/SideTerm.app/Contents/MacOS/SideTerm",
      "args": ["--mcp"]
    }
  }
}
```

You can also connect directly over **Streamable HTTP MCP** (`POST http://127.0.0.1:47821/mcp`) or plain **REST JSON** (`/health`, `/api/tabs`, `/api/output`, `/api/command`, `/api/keys`, `/api/panel`) using the `Authorization: Bearer <token>` header copied from Settings. All tokens are stored in your **macOS Keychain**, browser cross-origin and non-localhost `Host` headers are rejected (`403`), and **Ask Before AI Runs Commands** is enabled by default.

---

## Keyboard Shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘⇧\` | Toggle SideTerm globally (customizable in Settings) |
| `⌘K` | Open Command Palette & Quick Snippets |
| `⌘T` | New Tab (starts in `~`) |
| `⌘W` | Close active Split Pane (or Tab if single pane) |
| `⌘1` – `⌘9` | Switch to Tab 1–9 |
| `⌘D` | Split Pane Side-by-Side |
| `⇧⌘D` | Split Pane Top / Bottom |
| `⌘⌥←↑↓→` / `⌘[` `⌘]` | Navigate between Split Panes |
| `⌘F` | Find in Terminal scrollback |
| `⌘G` / `⇧⌘G` | Find Next / Previous |
| `⌘+` / `⌘-` / `⌘0` | Zoom Font In / Out / Reset |
| `⌘,` | Open Settings |

---

## Architecture

```text
SideTerm/
├── Package.swift                      # SwiftPM manifest (macOS 13+, SwiftTerm, KeyboardShortcuts)
├── Info.plist                         # App bundle metadata (non-sandboxed, AppIcon)
├── build.sh                           # Compiles release/debug .app bundle + AppIcon.icns
├── install.sh                         # Builds and installs into /Applications/SideTerm.app
├── Assets/
│   └── AppIcon.png                    # 1024×1024 glassmorphic macOS squircle logo
└── Sources/SideTerm/
    ├── AppDelegate.swift              # Menu bar, Dock icon, global hotkey, shortcuts, lifecycle
    ├── AppUpdater.swift               # In-app GitHub update check, background build, atomic relaunch
    ├── MCPServer.swift                # Universal localhost MCP (HTTP + --mcp stdio) & REST API server
    ├── SidePanel.swift                # Floating frosted NSPanel, gradients, CoreAnimation slides
    ├── TerminalTabManager.swift       # Multi-tab & split-pane tree, drag-and-drop, resize handle
    ├── EdgeHoverMonitor.swift         # 2px/250ms edge-hover peek, mouse-leave & blur auto-hide
    ├── CommandPaletteView.swift       # Cmd+K Spotlight-style snippet & action launcher
    ├── TerminalTheme.swift            # 11 vibrant/classic palettes, gradients, luminance contrast
    └── SettingsView.swift             # SwiftUI Settings window (@AppStorage, SMAppService)
```
