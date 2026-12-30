#!/bin/zsh
# Runs both test suites at the same time.
set -uo pipefail
cd "${0:A:h}/.."
python="$(command -v /opt/homebrew/bin/python3 || command -v /usr/local/bin/python3)"
"$python" -I Tests/player/test_player.py & player=$!
swift test --scratch-path build/test; core=$?
wait $player; script=$?
exit $(( core || script ))
