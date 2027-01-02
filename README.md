# Streamlink to IINA

<img src="docs/images/icon.png" alt="Streamlink to IINA app icon" width="96" align="right">

Watch Twitch and Kick streams in [IINA](https://iina.io) on macOS. Streamlink to IINA is a small native GUI for [streamlink](https://streamlink.github.io): it takes the page open in your browser and plays it in IINA instead of the web player.

Choose **Services > Streamlink to IINA** on a Twitch or Kick channel, or any other page streamlink supports, and the stream opens in IINA.

<img src="docs/images/favorites.png" alt="Favorite Twitch and Kick channels with their viewers, games and stream time" width="400"> <img src="docs/images/starting.png" alt="A Twitch stream on its way to IINA" width="400">

## Features

- Shows your favorite Twitch and Kick channels: who is live, for how long, what they play and how many people watch. One click starts the stream.
- Starts at once in the quality you picked last, or always in the one you set, up to 4K. **Choose Quality…** shows what the stream offers.
- Reconnects live Twitch and Kick channels after a dropped connection, in the same window.
- Says when a live stream has ended, and can wait for it to come back.
- Plays several streams at once, each in its own window.
- Offers updates, and installs them when you say so.
- English and Russian, following the system language.

## Quick start

1. Install what the app needs, with [Homebrew](https://brew.sh):

   ```sh
   brew install streamlink ffmpeg && brew install --cask iina
   ```

2. Download the zip from the [latest release](https://github.com/Fogucoco/streamlink-to-iina-gui/releases/latest), unpack it and move the app to Applications.
3. Open the app. macOS blocks it the first time: go to **System Settings > Privacy & Security** and click **Open Anyway**.
4. Open a Twitch or Kick channel in your browser. In the menu bar, click **Safari > Services > Streamlink to IINA** (if you use another browser, its name is there instead of Safari). When macOS asks, allow access to the browser.
5. The stream opens in IINA. To pick another quality, click **Choose Quality…** while it is loading.

Best with [IINA Stream Chat](https://github.com/Fogucoco/iina-stream-chat), which shows Twitch and Kick chat in IINA's sidebar.

## Requirements

- macOS 15 or later, on Apple silicon or Intel. The app may also work on macOS 13 and 14, but this isn't guaranteed.
- IINA, streamlink and ffmpeg. With [Homebrew](https://brew.sh):

  ```sh
  brew install streamlink ffmpeg
  brew install --cask iina
  ```

  If something is missing, the app shows what it is, with the command to install it.

- For the Services menu: Safari, Chrome, Edge, Brave, Arc, Vivaldi, Opera or Chromium. With other browsers, paste the link by hand.

## Install

1. Download the zip from [Releases](https://github.com/Fogucoco/streamlink-to-iina-gui/releases/latest), unpack it and move the app to Applications.
2. Open the app. macOS blocks it, because it isn't notarized by Apple.
3. Go to **System Settings > Privacy & Security**, scroll down and click **Open Anyway**.

## Use

**From the browser:** in the menu bar, click **Safari > Services > Streamlink to IINA** (if you use another browser, its name is there instead of Safari). The first time, macOS asks whether the app may control the browser. It needs this to read the address of the tab.

**From your favorites:** open the app and click a live channel.

**By hand:** open the app, click **+**, paste a link or type the name of a Twitch or Kick channel, and click **Play**. The app opens the site where the channel is live, and asks if it is live on both.

### Quality

After the installation, you pick from the list of qualities for every stream. To start streams at once instead, choose a default quality in the [settings](#settings). Then the app doesn't load the list first, and while a stream is loading:

- **Choose Quality…** shows all qualities of the stream.
- **Play Best Now** starts the best one.
- **Cancel** goes back to the favorites. If you started from the browser, it closes the window. If IINA is already opening, it quits again.

<img src="docs/images/choose-quality.png" alt="Choosing the quality of a Twitch stream before it opens in IINA" width="400">

### Favorites

To add a channel, click **+**, type its name or paste its link, and press Return or click **Add to Favorites**. The app looks for a name on both Twitch and Kick, and asks if it finds it on both. The star in the stream window adds the channel too.

To remove a channel, point at it and click the star.

Live channels are at the top, sorted by viewers. The others follow, and those whose streams you started most often in the last 30 days come first. The app counts this on your Mac only.

While the list is open, the app asks Twitch and Kick about these channels once a minute, without a login. It uses the same interfaces as their websites. They are not official, so the status may stop working one day. Starting a stream doesn't depend on them.

If the service is missing from the menu, turn it on in **System Settings > Keyboard > Keyboard Shortcuts > Services > General**. You can give it a shortcut in the same place.

After playback starts, the app has no window and no icon. It quits by itself when the last player is closed.

## Settings

Click the gear under your favorites, or choose **Streamlink to IINA > Settings…** (⌘,) while a window of the app is open.

<img src="docs/images/settings.png" alt="The settings of Streamlink to IINA" width="400">

- **Default quality:** with **Manual**, the app shows the list of qualities for every stream, with your last choice selected. With any other setting, streams start at once in that quality, with 60 frames per second if the stream has them, and picking another one counts for that stream only.
- **If not available:** (not for **Manual** and **Best**) what to do if a stream doesn't have that quality: play the next lower, the next higher or the best one, or show the list.
- **Recommend the IINA Stream Chat plugin:** the "Chat beside the video" line. It is never shown while the plugin is installed.
- **Offer updates:** see [Updates](#updates). **Check Now** looks for a new version at once.
- **Reset Settings…** sets the quality and the recommendation back, and the order of the favorites if you want. Your favorite channels stay.

## When a stream drops or ends

If the connection breaks, the app shows what it is doing and reconnects in the same IINA window. If the channel goes offline, it can wait for the stream to come back.

<img src="docs/images/reconnecting.png" alt="Reconnecting to a live stream after a dropped connection" width="400"> <img src="docs/images/wait-for-stream.png" alt="Waiting for an offline channel to come back" width="400">

## Chat beside the video

Twitch and Kick chat in IINA's sidebar comes from a separate plugin, [IINA Stream Chat](https://github.com/Fogucoco/iina-stream-chat). It is optional. Install it in IINA, in **Settings > Plugins > Get Plugins…**, where it is called Stream Chat.

## Updates

The app looks for a new version once a day and asks what to do:

- **On Quit** loads the update in the background and installs it when the app quits.
- **Update Now** installs it at once. The app opens again and starts the same stream.
- **Skip Version** doesn't offer this version again. Use it if you go back to an older version.
- Closing the window puts the question off for a day.

If you are opening a stream, it loads behind the window and starts after you choose. While a stream is playing, the app doesn't ask.

To stop this, turn off **Offer updates** in the settings. To check at once, click **Check Now** there. Updates come from this repository's releases, through [Sparkle](https://sparkle-project.org), and are installed only if their signature is right.

Version 1.0.0 doesn't ask: it updates by itself when it quits.

After an update, macOS may ask for access to the browser again. The app has no permanent signature, so macOS takes every version for a new app.

## Logs

`~/Library/Logs/Streamlink to IINA` holds the app's log and the logs of the last ten playback sessions. They contain the links you opened.

## Build

You need Xcode.

```sh
./build.sh              # build/Streamlink to IINA.app
./build.sh --install    # also copy it to ~/Applications
./scripts/test.sh       # all tests
./scripts/test-update.sh  # updates test copies of the built app
./scripts/package.sh    # zip and update feed for a release, in dist/ (needs the update key)
```

## Contributing

This app is entirely vibe-coded: all of its code was written by AI. Contributions are welcome, see [CONTRIBUTING.md](CONTRIBUTING.md). Report security problems [in private](SECURITY.md). What changed in each version is in the [changelog](CHANGELOG.md).

## License

[MIT](LICENSE)
