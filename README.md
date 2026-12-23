# AI Notch Monitor

See which ChatGPT, Codex and Claude chats are working or finished without switching apps. Hover over the top of your MacBook screen and open the ✨ tab. Click a chat to return to it.

AI Notch Monitor is an independent fork of [Boring Notch](https://github.com/TheBoredTeam/boring.notch). It keeps the music controls, calendar and drag-and-drop file shelf.

## Two ways to see activity

**Usage grid** puts limits and reset times beside one shared list. Click a provider to filter the chats.

![Usage grid showing two working chats and two finished chats](docs/usage-grid.png)

**Side by side** gives each provider a column. Click a heading for details.

![ChatGPT and Claude activity in separate columns](docs/side-by-side.png)

Choose a layout and drag providers into your preferred order in **Settings → AI Activity**. Only connected providers appear in the notch. The screenshots use sample chats.

## Build and run

The app targets macOS 14 or later. The build requires Python 3.9 or newer, recent Apple Command Line Tools or Xcode, and internet access to fetch pinned dependencies. Tested on Apple silicon with Swift 6.3.3 and the macOS 26.5 SDK.

```sh
git clone https://github.com/owenlu09-png/ai-notch-monitor.git
cd ai-notch-monitor
python3 -B Integrated/build.py
open "build/AI Notch Monitor.app"
```

Quit other notch apps first so their hover areas do not overlap. The build script signs the app locally by default. It also creates a ZIP for the build Mac’s architecture. This fork does not install updates from the upstream release channel.

## Connect your apps

Open **Settings → Connections**. Each source is optional.

| Source | What to connect | What appears |
| --- | --- | --- |
| ChatGPT Desktop and Codex | Choose `~/.codex` with **⌘⇧G** in the folder picker | Combined activity, available usage windows and recorded local tokens |
| Claude Desktop | Choose **Connect chats…** and allow macOS Accessibility if you trust the app | Visible chat titles and reply status |
| Claude Code | Choose `~/.claude/projects` after your first session | Local sessions and recorded tokens |
| Claude usage and Code links | Choose `~/Library/Application Support/Claude` | Available usage samples and links to Desktop Code sessions |

The AI reader works locally. It needs no API key. Folder access is read-only. Claude Desktop monitoring uses a broad macOS Accessibility permission and checks the visible Claude interface every three seconds while connected, even with the notch closed. Chat titles can appear on your screen. Disconnect any source in Settings.

### Limitations

Desktop apps can change what they expose. The notch can miss brief replies or chats outside the local cache. Usage bars appear only when there is data. Ordinary ChatGPT conversations do not expose token totals. A Claude Code session without a desktop link copies a resume command when clicked.

See the [setup and troubleshooting guide](AI-NOTCH.md) for usage calculations, permissions and examples. Run `bash Integrated/test.sh` to test with synthetic data.

## Credits and license

Based on [TheBoredTeam’s Boring Notch](https://github.com/TheBoredTeam/boring.notch/tree/b7611bbf32c627a3427408fc142486900d71a23f). This fork adds local AI activity, usage tracking, connection and layout settings, and changes hover and retraction behavior. Modified December 23, 2026.

Thanks to the upstream contributors, [@maxtron95](https://github.com/maxtron95) for the app icon, [MediaRemoteAdapter](https://github.com/ungive/mediaremote-adapter) and [NotchDrop](https://github.com/Lakr233/NotchDrop). This project is independent of OpenAI and Anthropic.

[GNU GPL v3](LICENSE) · [Third-party notices](THIRD_PARTY_LICENSES)
