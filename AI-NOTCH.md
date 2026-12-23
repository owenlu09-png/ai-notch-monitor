# AI Notch Monitor

AI Notch Monitor adds a shared activity tab for ChatGPT, Codex, Claude Desktop and Claude Code to Boring Notch’s music controls, calendar and file shelf. It keeps its own settings.

On an Apple silicon Mac running macOS 14 or later, [download the ZIP](https://raw.githubusercontent.com/owenlu09-png/ai-notch-monitor/8cfaa3ca0a6368e163ca3836e776b2eadf12530a/AI-Notch-Monitor-1.0.0-arm64.zip), unzip it and move **AI Notch Monitor.app** to Applications. The app is signed locally without Apple notarization, so macOS may block it. If you [build from source](README.md#build-from-source), open `build/AI Notch Monitor.app`. Quit the standalone preview and any other running copy of Boring Notch to avoid overlapping hover targets.

## First launch

1. Choose **Get started** and finish setup. Choose Spotify as the music source and allow calendar access if you want those features.
2. Hover over the top center of the screen. The notch stays invisible at rest and fades out at the end of retraction.
3. Open **Settings → Connections** from the notch gear or menu bar. If nothing is connected, the sparkles tab also has an **Open Settings** shortcut. To add ChatGPT and Codex, click **Connect…** on their row, press **⌘⇧G**, enter `~/.codex`, press Return and confirm the selection. The app reuses an existing folder selection.
4. Select the sparkles tab in the notch. **Activity** shows working chats first, followed by unread completions. When both providers are connected, click a provider to filter the list and click again to clear the filter.
5. To return to AI activity each time you hover, enable **Remember last tab** in settings and leave the sparkles tab selected.

Use **Settings → Connections** to disconnect any source. Removing a folder clears the saved access bookmark and leaves your chats intact.

## Customize AI Activity

Open **Settings → AI Activity** and choose a preview. **Usage grid** puts usage on the left with a shared activity list on the right. Click a provider to filter the list. **Side by side** puts each app’s chats below its usage. Click an app heading to see its full details and choose **All chats** to return.

Drag a row under **Model order** or use its arrow buttons. The previews follow the order, and the notch uses it the next time you open the AI tab. ChatGPT Desktop and Codex share one position, as do Claude Desktop and Claude Code. Disconnected apps stay hidden and retain their positions. **Reset to Defaults** restores Usage grid and the original order while preserving all connections.

## Connect Claude

Open **Settings → Connections**. Each connection is optional. For regular Claude chats, only the first one is needed.

- **Claude Desktop → Connect chats…** allows the notch to check Claude’s visible conversation titles, links and response controls using macOS Accessibility. Once enabled, it checks every three seconds even when the notch is closed. The list is held in memory. A detected reply shows as Working, then Finished until you view it. Short replies, hidden chats and controls that Claude does not expose can be missed. Open a chat from the list to return to Claude. **Disconnect chats** stops monitoring.
- **Claude Code → Connect…** accepts `~/.claude/projects` or `~/.claude` after a local session exists. The notch reads top-level session logs for titles, activity and reported tokens, including cached input. It counts repeated message IDs once. Recent completions stay for up to 24 hours. For a terminal session, clicking its row copies a `claude --resume` command and dismisses the completion locally. Run the command in the project directory to resume.
- **Desktop usage and Code links → Connect…** accepts `~/Library/Application Support/Claude` for local Desktop Code session links and usage history. Matching Desktop and terminal sessions share a row. This folder alone does not provide regular Desktop chats.

Claude shows a usage bar only when local data contains a current percentage. An empty usage record leaves room for activity. Only Code sessions with recorded usage contribute to the token total. The integration does not require an API key or change Claude settings.

When connected, the helper asks Claude Desktop to expose its Accessibility tree. **Live** means the reader can see the chat interface. If the chat URL is missing, it tries to match the window title to a unique sidebar link. **Window title only** means the notch can bring Claude forward but cannot open that specific chat by link. **Waiting for a Claude window** means Claude is running without a readable window.

### If Accessibility is already on

After an update, macOS may still show the old build as approved. If **Settings → Connections** keeps showing **Allow Accessibility**, open **System Settings → Privacy & Security → Accessibility**. Select only **AI Notch Monitor** and remove it with **−**. Use **+** to add the copy of **AI Notch Monitor.app** you’re running and enable access if you trust it. The original **boringNotch** is a separate app. Open Claude Desktop and check for **Live** in Connections. If needed, quit and reopen AI Notch Monitor.

## Local build and preview

The integrated app is locally signed. Automatic updates from the stock Boring Notch release channel are disabled to preserve the AI tab. To rebuild both the app and ZIP from the repository root, quit the integrated app and run `python3 -B Integrated/build.py`. This build uses Python 3.9 or later and Apple’s Command Line Tools. The first build fetches pinned dependencies. The scripts use the Command Line Tools SDK if present. Set `SDKROOT` to a macOS SDK matching your Swift compiler to override it.

By default the build uses ad hoc signing, which ties the [app identity](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements) to that particular build. If you already have an Apple Development identity, set `BORING_NOTCH_SIGN_IDENTITY` to its full name or fingerprint from `security find-identity -v -p codesigning` for each build. The app, helper and media framework will use that identity. Switching signing identities may require a new approval.

The original `build/AI Notch.app` is a separate preview. **Show sample** demonstrates the four-provider layout. **Back to live** returns to local Codex data. Sample chats never open external apps or change live read state. Rebuild the preview separately with `zsh Preview/build.sh`.

## What the panel measures

- The panel refreshes every two seconds while it is visible. It reads local SQLite state and session events without credentials, database writes, or network requests. Chat titles are visible on screen. Opening a chat sends its normal conversation link to the installed desktop app.
- **Desktop** uses only ChatGPT conversations from `sqlite/codex.db`. The desktop app controls when it syncs. The notch marks a chat Working if its account and conversation match a current entry in `active_chat_turns` from the last 24 hours. It marks unread completions Finished based on the catalog’s unread flag. Short replies and conversations missing from the local cache may never appear in Activity. Opening a completed row dismisses that update locally. If the catalog contains multiple accounts, the app hides Desktop activity to avoid mixing chats.
- **Shared usage** shows the last unexpired weekly allowance reported for a recognized Pro plan in local Work or Codex desktop session events for that same account. Hover for the sample time. It can lag behind ChatGPT. See [OpenAI’s shared usage guide](https://help.openai.com/en/articles/20001625-understanding-chatgpt-and-codex-shared-usage-limits) and check **Settings → Usage** in ChatGPT for current numbers. **Local Work tokens** sums recorded top-level ChatGPT Work sessions on this Mac. The catalog does not expose a token total for ordinary ChatGPT conversations.
- **Codex tokens** includes local Codex chats, archived chats and agents. ChatGPT Work sessions and internal approval reviews are excluded. This keeps the two subtotals separate. When there is no verified shared allowance, the combined view labels available Codex-only limits explicitly. Working comes from recent start events, and unread status uses local receipts or unread IDs. If neither is available, recent completions are shown for up to 24 hours. Aborted turns are excluded from finished activity.
- These data formats are private to the installed desktop app and can change between releases. The standalone preview remains on its original Codex reader.

## Test the integration

Run `bash Integrated/test.sh` from the repository root. It builds four Swift test executables, runs them against synthetic data, and type-checks the standalone preview. The tests cover malformed catalog rows, log replacement, account separation, read status, links, usage, Claude window matching and layout preferences.

The test binaries are in the newest `build/integrated/tests.*` directory. Run `AIActivityLayoutTests --render` from the repository root to render the synthetic layouts. Run `DesktopActivity --live` or `ClaudeActivityTests --live` only if you want to check your own local files. They report aggregate counts and availability.

## App icons

The public build asks macOS for the icons of installed ChatGPT and Claude apps. It uses a letter if an icon is unavailable. Product names and marks belong to their respective owners.
