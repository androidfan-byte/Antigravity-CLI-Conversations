# Antigravity CLI Conversations

A native macOS SwiftUI + AppKit conversation manager for `antigravity-cli` (`agy`). Browse, search, read, rename, resume, and clean up conversations stored in `~/.gemini/antigravity-cli/brain/`.

![Antigravity CLI Conversations demo](assets/app-demo.png)

## Features

- **Conversation Browser**: Lists conversations by title (instead of UUID), workspace, step count, size, and relative timestamp, with search, sorting, inline rename, and live file watching.
- **Readable Transcript Viewer**: Renders Markdown headings, bullet lists, and inline code pills cleanly, collapses consecutive assistant headers, and includes **Thinking**, **Tool Steps**, and **Errors** filter pills.
- **Pop-Out Windows & Resume**: Double-click any conversation to open a standalone transcript window, or click **Open in Antigravity** to resume it in `Terminal.app` (`agy --resume <id>`).
- **Incinerator Staging Bin**: Stage multiple conversations for deletion (`Move to Incinerator`), review them together, restore with `Cmd+Delete`, or permanently delete them across all related folders with **Incinerate**.
- **Native macOS Performance**: Asynchronous background parsing, bounded LRU transcript cache, persistent split-view sidebar width, and a custom generated `.app` icon.

## Precompiled App

Download `Antigravity-Conversations.dmg` from **Releases** (or unzip `Antigravity-Conversations-macOS.zip` from this repository) and drag **Antigravity Conversations.app** into `/Applications`.

> **macOS Gatekeeper note:** Since this app is not notarized with an Apple Developer ID, macOS may show an unidentified-developer warning on first launch. Right-click **Antigravity Conversations.app** → **Open** (or run `xattr -cr "/Applications/Antigravity Conversations.app"` in Terminal) to allow it.

## Requirements

- macOS 14.0 (Sonoma) or later
- Swift 5.9+ (Xcode or Xcode Command Line Tools)
- `antigravity-cli` (`agy`) installed for resuming conversations in Terminal
## Build & Install from Source

Clone the repository and run the build script to compile a Release binary, generate the app icon, and install `/Applications/Antigravity Conversations.app`:

```bash
git clone https://github.com/androidfan-byte/Antigravity-CLI-conversations.git
cd Antigravity-CLI-conversations
./build_app.sh
```

Then launch **Antigravity Conversations** from `/Applications`.

## Running Tests

```bash
swift run AntigravityCoreTestRunner
```

## Project Structure

- `Sources/AntigravityCore/` — Conversation discovery, SQLite/annotation metadata reading, transcript & Markdown block parsers, and bounded cache.
- `Sources/AntigravityConversations/` — SwiftUI + AppKit macOS app (`AntigravityConversationsApp`, `ContentView`, `TranscriptView`, `ConversationStore`).
- `Tests/AntigravityCoreTests/` — Unit and core test runner (`AntigravityCoreTestRunner`).
- `build_app.sh` — Release build, icon generator, and `.app` bundle packager.

## License

MIT — see [LICENSE](LICENSE).

## AI Disclaimer

This project was built with AI assistance. Please review the code before running it in your environment.
