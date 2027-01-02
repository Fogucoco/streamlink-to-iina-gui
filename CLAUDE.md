# CLAUDE.md

Native macOS app (Swift, SwiftUI + AppKit) that plays the front browser tab in IINA through streamlink. Swift package, no Xcode project.

## Git rule

Push once per prompt of the user: do all the work for the prompt, then commit and push everything before ending the turn, without waiting for a separate command. If nothing changed, there is nothing to push. If the push fails, say so. Small commits, one per finished step, messages in English.

`main` is protected: work in a branch and open a pull request. It is merged with squash, with green checks and only when the user says so.

The repository is public. Never commit secrets, personal data or paths from the home folder. Commit with the GitHub noreply address (set in the local git config). Don't publish a release until the user says so.

## Commands

```sh
./build.sh               # universal app in build/, signed ad hoc
./build.sh --install     # also into ~/Applications, refreshes the Services menu
./scripts/test.sh        # Swift and Python tests in parallel
./scripts/test-update.sh # updates copies of the built app, without windows or the private key
./scripts/package.sh     # release zip and update feed in dist/; needs the list of the version in CHANGELOG.md
./scripts/simulate.sh    # the real app and IINA with a fake stream that ends and comes back; --drop breaks the connection instead
swift test --scratch-path build/test --filter QualityTests
python3 -I Tests/player/test_player.py PlayerTests.test_recording_ends_quietly
"build/Streamlink to IINA.app/Contents/MacOS/StreamlinkToIINA" --render-ui <folder>   # pictures of every window state
"build/Streamlink to IINA.app/Contents/MacOS/StreamlinkToIINA" --render-readme docs/images   # the README's pictures, with title bars and invented channels
```

Builds and the Python tests fail in Claude Code's sandbox (compiler temp files, Unix sockets), so run them outside it.

## Layout

- `Sources/StreamCore`: logic without UI, covered by tests. Qualities, channels and links, favorites and their live status, settings (`Preferences`), error texts, tool and plugin lookup, processes, logs, `PlayerSession`.
- `Sources/StreamlinkToIINA`: the app. `AppDelegate` (service, windows, sessions, quitting), `StreamModel` (state of one window), `StreamView`, `Windows` (window and error dialogs), `Browser` (tab address), `Favorites…`, `SettingsWindow`, `DependencyWindow`, `UpdateWindow` with `Updates`, `PluginTip`, `Cards` and `Dialogs` (shared parts).
- `Resources/safari-to-iina-player`: the Python script that connects streamlink, ffmpeg and IINA.
- `CHANGELOG.md`: every change that users notice goes into "Unreleased". The app shows the first four points of a version in its update window.
- `build.sh` writes Info.plist, including the `NSServices` entry.

## Decisions

- **Player script stays in Python.** It came from the user's Quick Action, and its workarounds for reconnects, fragmented MP4 and false ends of stream are proven in real use. Change only what a task needs.
- **Script events.** The script reports `quality`, `ready`, `started`, `opened`, `failed`, `ended` and `closed` as JSON lines on stdout; its docstring describes them. IINA's own output goes to the log so that it can't mix with them.
- **IINA opens on the first data**, so an offline channel leaves no empty window. A failure before that is not retried, even with `--live`.
- **Errors are dialogs, never notifications** (the user's choice). A sheet if the window stays open (typed link, or no link in the tab), otherwise a separate non-modal dialog. Never `runModal`: it would block other windows and Services requests. The one exception is a mistake in the field (`Failure.hint`): a line under it, so that it can be corrected at once.
- **One look** (`Cards.swift`): a caption with the channel's picture, a white card with rows, then the buttons. Questions and errors are own views (`Dialogs.swift`), not `NSAlert`. Only Sparkle's "checking" and "up to date" windows are not ours.
- **Steps of a start**: quality, stream, IINA. Each has its own event (`quality`, `ready`, `started`), so the window shows where it is stuck. Steps and list have the same height.
- **Direct start**: with a fixed quality, a stream starts at once (`Preferences.request`), because loading the list first takes as long again. With "Manual", the default, `request` is nil and the list comes first. `QualityRequest` tells streamlink the replacements too ("If not available"). The list appears only for "Choose Quality…", for "Show the list", or for a typed page that isn't a channel, which gets its title from there. The picture and title of a channel that isn't a favorite come from one extra request (`FavoritesModel.learn`), and nothing waits for it.
- **Quality names**: the settings have only heights, because most streams have one frame rate per height. "720p" there means 720p60, or else 720p with fewer frames; "If not available" counts only if the height is missing. In the list, "160p" and "160p30" are the same quality and people see the short name. While a stream starts, the window names a quality only when it is certain, from the script's `quality` event: a replacement may be played instead.
- **Remembered quality** (preselected in the list with "Manual") changes only when the user picks something other than the preselected quality in the list. Otherwise one stream with low qualities would lower the choice for good. With a fixed quality in the settings it doesn't change at all.
- **Window opened by hand or by the service** (`StreamModel.isTyped`): by hand, "Cancel" returns to the favorites and the plugin tip is in the main window. Until IINA is in front, "Cancel" also quits the IINA that is opening (`quitPlayer`); every session has an IINA process of its own. From the service, "Cancel" closes the window and the tip is beside the quality list. Nothing may change the height of the stream window while it loads.
- **Favorites**: live channels by viewers, then live ones with hidden viewers, offline, no answer, banned, missing. Within a group, by launches in the last 30 days (`Launches`), then as added. Any started stream counts. The order is frozen while the pointer is over the list. Statuses come from the sites' unofficial interfaces, once a minute while the list is visible. Twitch allows 15 channels per query and 35 queries per request.
- **Names**: a name is looked up on Twitch and Kick at once. If a site doesn't answer, ask the user, never guess. Kick: 404 means that the channel doesn't exist, `is_banned` is believed.
- **Missing programs**: `whenReady` in `AppDelegate` shows `DependencyWindow` before anything else, and then does what the user wanted.
- **Updates** are never installed without a yes, so that users can go back to an older version. `Updates` is Sparkle's user driver; Sparkle's own windows appear only for a check by hand. While the question is open, streams load but are held: the script runs with `--hold` and opens IINA only on `open`. No question while a stream plays. Version 1.0.0 still updates by itself.
- **Reset** never removes favorite channels.
- **Live** means a Twitch or Kick channel. `Channel` follows `src/core/channel.ts` of iina-stream-chat; keep them in step. Channels are opened with a clean URL, because mpv splits `script-opts` at commas.
- **Python** comes from the first line of the streamlink script, then from known folders. Never `/usr/bin/python3`: without the Command Line Tools it opens an install dialog.
- **Processes** run in their own group (`ChildProcess`). When the leader exits, the rest of the group is killed. IINA gets its own session, so this never touches it.
- **Tab address** is read by `osascript` in the background: `NSAppleScript` would block the main thread while macOS shows its permission dialog.
- **End of a live stream**: "No playable streams found" is the site's own answer, so no more attempts follow. `ended` is sent when the player has shown its buffer, so the dialog appears as the picture stops. Network errors use all reconnect attempts first. After `ended` the script holds the IINA window until the app sends `resume` or `stop` on its stdin. The app offers to wait and does the checks itself, all in one window (`WaitModel`).
- **Trouble window**: when a live picture stands still for 10 s, the script sends `trouble` and the app shows what it is doing (`TroubleWindow`). It takes no focus and closes on `moving`. Not during Twitch ad breaks, which streamlink leaves out. The attempts belong to the script; "Try Now" uses up one of them, so it can't be abused. "Hide" only closes the window, "Stop Trying" ends the attempts without a dialog.
- **Waiting** (`WaitPlan`): up to 15 minutes, a check every 15 s, after 3 minutes every 30 s. "Try Now" has a growing pause, and "429" means two minutes of silence. Keep request rates low: Twitch can hide a rate limit behind "No playable streams".
- **IINA in front**: since macOS 14 only the active app can pass its place on, and IINA is started by a background script. So the window stays until IINA has a window on screen, hands over activation, and only then closes. `HandoverPlan` has the rules and the time limits. The log lines `handover:` show which app was in front.
- **IINA window size**: `--mpv-geometry=x70%`, because 1080p is small on Retina displays. Left out if the user has set a size in IINA.
- **Presence**: `LSUIElement`; the Dock icon exists only while a window is open. The app quits when no window (also settings, missing programs, update), dialog, session or update download is left. Command-Q during playback only closes the windows.
- **Languages**: texts are pairs in code, `tr("English", "Русский")`. Only the browser permission text lives in `Resources/*.lproj`.
- **Bundle ID** `app.streamlink-to-iina`: changing it resets the user's permissions and settings.
- Deployment target macOS 13, supported from macOS 15. Anything newer than 13 needs an availability check and a fallback.
