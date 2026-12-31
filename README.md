# Streamlink to IINA

A small macOS app that plays the page open in your browser in [IINA](https://iina.io), through [streamlink](https://streamlink.github.io).

Choose **Services > Streamlink to IINA** on a Twitch or Kick channel, or any other page streamlink supports. Pick a quality, press **Play**, and the stream opens in IINA.

- Remembers the quality you picked last.
- **Play Best Now** starts the best quality without waiting for the list.
- Reconnects live Twitch and Kick channels after a dropped connection, in the same window.
- Says when a live stream has ended, and can wait for it to come back.
- Plays several streams at once, each in its own window.
- English and Russian, following the system language.

## Requirements

- macOS 15 or later, on Apple silicon or Intel. The app may also work on macOS 13 and 14, but this isn't guaranteed.
- IINA, streamlink and ffmpeg. With [Homebrew](https://brew.sh):

  ```sh
  brew install streamlink ffmpeg
  brew install --cask iina
  ```

- For the Services menu: Safari, Chrome, Edge, Brave, Arc, Vivaldi, Opera or Chromium. With other browsers, paste the link by hand.

## Install

1. Download the zip from [Releases](https://github.com/Fogucoco/streamlink-to-iina-gui/releases/latest), unpack it and move the app to Applications.
2. Open the app. macOS blocks it, because it isn't notarized by Apple.
3. Go to **System Settings > Privacy & Security**, scroll down and click **Open Anyway**.

## Use

**From the browser:** open the app menu next to the Apple logo (for example **Safari**), then **Services > Streamlink to IINA**. The first time, macOS asks whether the app may control the browser. It needs this to read the address of the tab.

**By hand:** open the app and paste a link.

If the service is missing from the menu, turn it on in **System Settings > Keyboard > Keyboard Shortcuts > Services > General**. You can give it a shortcut in the same place.

After playback starts, the app has no window and no icon. It quits by itself when the last player is closed.

## Chat beside the video

Twitch and Kick chat in IINA's sidebar comes from a separate plugin, [iina-stream-chat](https://github.com/Fogucoco/iina-stream-chat). It is optional.

## After an update

macOS may ask for access to the browser again. The app has no permanent signature, so macOS takes every version for a new app.

## Logs

`~/Library/Logs/Streamlink to IINA` holds the app's log and the logs of the last ten playback sessions. They contain the links you opened.

## Build

You need Xcode.

```sh
./build.sh              # build/Streamlink to IINA.app
./build.sh --install    # also copy it to ~/Applications
./scripts/test.sh       # all tests
./scripts/package.sh    # zip for a release, in dist/
```

## License

[MIT](LICENSE)
