# Orca HUD

A lightweight, native macOS SwiftUI menu bar HUD for monitoring **Orca** bots, multi-host coding agents, and orchestration decision gates.

## Features

- **Menu bar popover + global hotkey (`⌥Space`)**: Summon or dismiss your live agent status from anywhere without switching windows.
- **Attention-first triage**:
  - **Needs Attention (`等你处理`)**: Surfaces open orchestration human decision gates, unhandled inbox reports (`worker_done` / `ask` / errors), and bots/agents waiting for your input.
  - **Working (`正在干活`)**: Aggregates running bots, coding agents, and active orchestration workers across local Mac and paired remote Orca environments.
  - **Idle / Recent (`最近完成 / 空闲`)**: Collapsed by default so finished tasks stay out of your way.
- **Multi-host status strip**: Live reachability and active counts across `Mac` and paired remote Orca servers (via official `orca host list` & `--environment <env>`).
- **Zero private hacks**: Uses only official `orca` CLI JSON endpoints (`host list`, `bot list`, `agent list`, `orchestration inbox/gate-list/worker-list/run-list`).
- **Quiet-by-default notifications**: Optional native macOS notification only when a new item requires your attention.

## Requirements

- macOS 14+ (Sonoma or later)
- Swift 5.10+ / Xcode Command Line Tools
- [Orca](https://github.com/stablyai/orca) installed with the `orca` CLI available in PATH (e.g. `/opt/homebrew/bin/orca`)

## Build & Run

```bash
# Run unit tests
swift test

# Build OrcaHUD.app bundle
chmod +x scripts/build-app.sh
./scripts/build-app.sh

# Launch the menu bar app
open dist/OrcaHUD.app
```

To install permanently, drag `dist/OrcaHUD.app` into `/Applications` and add it to **System Settings → General → Login Items**.

## Author / 作者

**Eric Wang** — [GitHub](https://github.com/HuiW86)

Creator of [SkillNav](https://skillnav.dev), which helps Chinese developers discover, evaluate, and use AI Agent tools. More projects by the author: [skillnav.dev/works](https://skillnav.dev/works).

[SkillNav](https://skillnav.dev) 帮助中文开发者发现、评估和使用 AI Agent 工具。作者的其他作品见 [skillnav.dev/works](https://skillnav.dev/works)。

## License

MIT
