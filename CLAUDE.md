# CLAUDE.md

Native macOS app (Swift, SwiftUI + AppKit) that plays the front browser tab in IINA through streamlink. Swift package, no Xcode project.

## Git rule

Push once per prompt of the user: do all the work for the prompt, then commit and push everything before ending the turn, without waiting for a separate command. If nothing changed, there is nothing to push. If the push fails, say so. Small commits, one per finished step, messages in English.

The repository is private and will become public later. Never commit secrets, personal data or paths from the home folder. Commit with the GitHub noreply address (set in the local git config). Don't make the repository public and don't publish a release until the user says so.

## Commands

```sh
./build.sh               # universal app in build/, signed ad hoc
./build.sh --install     # also into ~/Applications, refreshes the Services menu
./scripts/test.sh        # Swift and Python tests in parallel
./scripts/package.sh     # release zip in dist/
./scripts/simulate.sh    # the real app and IINA with a fake stream that ends and comes back; --drop breaks the connection instead
swift test --scratch-path build/test --filter QualityTests
python3 -I Tests/player/test_player.py PlayerTests.test_recording_ends_quietly
"build/Streamlink to IINA.app/Contents/MacOS/StreamlinkToIINA" --render-ui <folder>   # pictures of every window state
```

Builds and the Python tests fail in Claude Code's sandbox (compiler temp files, Unix sockets), so run them outside it.

## Layout

- `Sources/StreamCore`: logic without UI, covered by tests. Qualities, channels and links, error texts, tool and plugin lookup, processes, logs, `PlayerSession`.
- `Sources/StreamlinkToIINA`: the app. `AppDelegate` (service, windows, sessions, quitting), `StreamModel` (state of one window), `StreamView`, `Windows` (window and error dialogs), `Browser` (tab address).
- `Resources/safari-to-iina-player`: the Python script that connects streamlink, ffmpeg and IINA.
- `build.sh` writes Info.plist, including the `NSServices` entry.

## Decisions

- **Player script stays in Python.** It came from the user's Quick Action, and its workarounds for reconnects, fragmented MP4 and false ends of stream are proven in real use. Change only what a task needs.
- **Script events.** The script reports `started`, `opened`, `failed`, `ended` and `closed` as JSON lines on stdout; its docstring describes them. IINA's own output goes to the log so that it can't mix with them.
- **IINA opens on the first data**, so an offline channel leaves no empty window. A failure before that is not retried, even with `--live`.
- **Errors are dialogs, never notifications** (the user's choice). A sheet if the window stays open (typed link, or no link in the tab), otherwise a separate non-modal dialog. Never `runModal`: it would block other windows and Services requests.
- **Remembered quality** changes only when the user picks something other than the preselected quality. Otherwise one stream with low qualities would lower the choice for good.
- **Live** means a Twitch or Kick channel. `Channel` follows `src/core/channel.ts` of iina-stream-chat; keep them in step. Channels are opened with a clean URL, because mpv splits `script-opts` at commas.
- **Python** comes from the first line of the streamlink script, then from known folders. Never `/usr/bin/python3`: without the Command Line Tools it opens an install dialog.
- **Processes** run in their own group (`ChildProcess`). When the leader exits, the rest of the group is killed. IINA gets its own session, so this never touches it.
- **Tab address** is read by `osascript` in the background: `NSAppleScript` would block the main thread while macOS shows its permission dialog.
- **End of a live stream**: "No playable streams found" is the site's own answer, so no more attempts follow. `ended` is sent when the player has shown its buffer, so the dialog appears as the picture stops. Network errors use all reconnect attempts first. After `ended` the script holds the IINA window until the app sends `resume` or `stop` on its stdin. The app offers to wait and does the checks itself (`WaitModel`).
- **Trouble window**: when a live picture stands still for 10 s, the script sends `trouble` and the app shows what it is doing (`TroubleWindow`). It takes no focus and closes on `moving`. Not during Twitch ad breaks, which streamlink leaves out. The attempts belong to the script; "Try Now" uses up one of them, so it can't be abused. "Hide" only closes the window, "Stop Trying" ends the attempts without a dialog.
- **Waiting** (`WaitPlan`): up to 15 minutes, a check every 15 s, after 3 minutes every 30 s. "Try Now" has a growing pause, and "429" means two minutes of silence. Keep request rates low: Twitch can hide a rate limit behind "No playable streams".
- **IINA in front**: since macOS 14 only the active app can pass its place on, and IINA is started by a background script. So the window stays until IINA's process is known (`opened`, mpv's `pid`), hands over activation, and only then closes.
- **IINA window size**: `--mpv-geometry=x70%`, because 1080p is small on Retina displays. Left out if the user has set a size in IINA.
- **Presence**: `LSUIElement`; the Dock icon exists only while a window is open. The app quits when no window, dialog or session is left. Command-Q during playback only closes the windows.
- **Languages**: texts are pairs in code, `tr("English", "Русский")`. Only the browser permission text lives in `Resources/*.lproj`.
- **Bundle ID** `app.streamlink-to-iina`: changing it resets the user's permissions and settings.
- Deployment target macOS 13, supported from macOS 15. Anything newer than 13 needs an availability check and a fallback.
