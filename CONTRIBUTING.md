# Contributing

Bug reports, ideas and pull requests are welcome. For a bigger change, please open an issue first, so that no work is wasted.

## Set up

You need Xcode, and Homebrew's Python, streamlink, ffmpeg and IINA to run the app:

```sh
brew install python streamlink ffmpeg && brew install --cask iina
./build.sh
./scripts/test.sh
```

These help without a real stream:

- `./scripts/simulate.sh` plays a made-up stream that ends and comes back, in the real app and IINA. With `--drop` the connection breaks instead.
- `"build/Streamlink to IINA.app/Contents/MacOS/StreamlinkToIINA" --render-ui <folder>` draws every window and dialog in every state, in both languages and in the dark look. With `--render-readme docs/images` it draws the pictures of the README.
- `./scripts/test-update.sh` updates test copies of the built app.

## The code

[CLAUDE.md](CLAUDE.md) describes the layout and the decisions behind it. It is written for an AI assistant but is just as useful for people. In short:

- Logic without UI belongs in `Sources/StreamCore` and has tests.
- The app runs on macOS 13 and later. Anything newer needs a fallback.
- All texts are in English and Russian: `tr("English", "Русский")`.
- Windows are made of the parts in `Cards.swift`. Errors are dialogs that don't block other windows.

Code written with AI is fine, as most of this project is. Please read and test it before you send it.

## Pull requests

- One topic per pull request, with a description of what you checked and what you could not.
- Add a line to the "Unreleased" part of [CHANGELOG.md](CHANGELOG.md) if users will notice the change.
- The tests and the build run for every pull request and must pass.
