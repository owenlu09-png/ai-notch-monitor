<h1 align="center">AI Notch Monitor</h1>
<p align="center">
  See what’s running in ChatGPT, Codex and Claude from your MacBook notch.
</p>
<p align="center">
  <a href="https://raw.githubusercontent.com/owenlu09-png/ai-notch-monitor/8cfaa3ca0a6368e163ca3836e776b2eadf12530a/AI-Notch-Monitor-1.0.0-arm64.zip"><strong>Download for Apple silicon</strong></a> &nbsp; · &nbsp;
  <a href="#get-started">Setup</a> &nbsp; · &nbsp;
  <a href="#choose-your-layout">Layouts</a> &nbsp; · &nbsp;
  <a href="#privacy-and-permissions">Privacy</a> &nbsp; · &nbsp;
  <a href="AI-NOTCH.md">User guide</a>
</p>

<p align="center"><img src="docs/usage-grid.png" width="790" alt="Usage grid with two active tasks, two finished replies and a usage reset time"></p>

Hover over the notch to check a running task, see how much usage you have left, or jump back to a finished reply. Move away and the panel retracts. Music controls, your calendar and the file shelf are one tab away.

## Choose your layout

**Usage grid** puts usage beside a shared activity list. In the example above, Codex is fixing the sidebar and Claude Code is reviewing a pull request. Two finished replies are waiting below. Select a provider to filter the list.

**Side by side** puts each provider’s conversations below its usage bar. Select a heading to see details, then choose **All chats** to go back.

<p align="center"><img src="docs/side-by-side.png" width="790" alt="The same four example conversations grouped under ChatGPT and Claude"></p>

Both previews use sample chats and usage figures. Open **Settings → AI Activity** to switch layouts and drag providers into your preferred order. Only connected apps appear. If you use one provider, it fills the panel.

## Get started

Requires **macOS 14 or later**. The [Apple silicon ZIP](https://raw.githubusercontent.com/owenlu09-png/ai-notch-monitor/8cfaa3ca0a6368e163ca3836e776b2eadf12530a/AI-Notch-Monitor-1.0.0-arm64.zip) is signed locally without Apple notarization. macOS may block the first launch. You can also [build from source](#build-from-source).

1. Unzip the download and move **AI Notch Monitor.app** to Applications. Quit other notch apps to avoid overlapping hover areas.
2. Open **AI Notch Monitor** and choose **Settings → Connections**. Connect the sources you want. In the folder picker, press **⌘⇧G** to enter a path.
3. Hover over the notch and select the sparkles tab. Click a chat to return to it.

| Source | Connection | What you’ll see |
| --- | --- | --- |
| ChatGPT Desktop and Codex | Choose `~/.codex` | Combined activity, available usage windows and recorded local tokens |
| Claude Desktop | **Connect chats…** | Visible conversations and reply status |
| Claude Code | Choose `~/.claude/projects` | Local sessions and recorded tokens |
| Claude usage and Code links | Choose `~/Library/Application Support/Claude` | Available usage samples and links to Desktop Code sessions |

Usage bars depend on what each app reports. Ordinary ChatGPT conversations do not expose token totals. For a terminal session without a desktop link, clicking the row copies a Claude Code resume command.

## Privacy and permissions

The AI reader works locally with read-only folder access and needs no API key. Chat titles appear on screen. Disconnect any source in Settings.

Claude Desktop tracking is optional. It uses macOS Accessibility, a broad system permission, to check the visible Claude interface every three seconds even when the notch is closed. Brief replies, hidden chats and conversations missing from the local cache can be missed.

See the [user guide](AI-NOTCH.md) for account handling, usage calculations, permission troubleshooting and limitations.

## Build from source

Use Python 3.9 or newer and recent Apple Command Line Tools or Xcode. The first build downloads pinned dependencies. Tested on Apple silicon with Swift 6.3.3.

```sh
git clone https://github.com/owenlu09-png/ai-notch-monitor.git
cd ai-notch-monitor
python3 -B Integrated/build.py
open "build/AI Notch Monitor.app"
```

Run `bash Integrated/test.sh` to test the readers and layouts with synthetic data. The build script signs the app locally and creates a ZIP for your Mac’s architecture. This fork does not install updates from the upstream release channel.

## Credits and license

AI Notch Monitor is an independent fork of [Boring Notch by TheBoredTeam](https://github.com/TheBoredTeam/boring.notch/tree/b7611bbf32c627a3427408fc142486900d71a23f). This version adds AI activity, usage tracking, connection and layout settings, and changes hover and retraction behavior. Modified December 23, 2026.

Thanks to the upstream contributors, [@maxtron95](https://github.com/maxtron95) for the app icon, [MediaRemoteAdapter](https://github.com/ungive/mediaremote-adapter) and [NotchDrop](https://github.com/Lakr233/NotchDrop). This project is independent of OpenAI and Anthropic.

[GNU GPL v3](LICENSE) · [Third-party notices](THIRD_PARTY_LICENSES)
