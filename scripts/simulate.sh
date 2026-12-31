#!/bin/zsh
# Shows the end of a live stream in the real app and IINA, with a made-up stream instead of streamlink.
# Nothing is requested from Twitch by streamlink. The stream runs for 20 s, is offline for 60 s and comes back.
# With --drop the connection breaks instead, and the app reconnects by itself.
#   ./scripts/simulate.sh [--drop] [seconds live] [seconds away]
set -euo pipefail
cd "${0:A:h}/.."
drop=False
if [[ "${1:-}" == --drop ]]; then drop=True; shift; fi
live="${1:-20}" offline="${2:-60}"

app="$HOME/Applications/Streamlink to IINA.app"
[[ -d "$app" ]] || app="$PWD/build/Streamlink to IINA.app"
if pgrep -x StreamlinkToIINA >/dev/null; then
  echo "Streamlink to IINA is running. Close its windows and players, then run this again." >&2
  exit 1
fi
python="$(command -v /opt/homebrew/bin/python3 || command -v /usr/local/bin/python3)"
ffmpeg="$(command -v /opt/homebrew/bin/ffmpeg || command -v /usr/local/bin/ffmpeg)"

bin="$PWD/build/simulation"
rm -rf "$bin"
mkdir -p "$bin"
ln -s "$ffmpeg" "$bin/ffmpeg"
{ echo "#!$python"; echo "LIVE, OFFLINE, DROP = $live, $offline, $drop"; cat scripts/fake-streamlink.py } > "$bin/streamlink"
chmod +x "$bin/streamlink"

if [[ "${SIMULATE_PREPARE_ONLY:-}" == 1 ]]; then exit 0; fi
open -a "$app" --env STREAMLINK_TO_IINA_BIN="$bin" --args --link "https://www.twitch.tv/streamlink_simulation"
if [[ $drop == True ]]; then
  echo "Press Play. ${live} s later the connection breaks for ${offline} s. The app reconnects by itself."
else
  echo "Press Play. ${live} s later the stream ends: choose to wait. It comes back after ${offline} s."
fi
