#!/bin/zsh
# Runs both test suites at the same time.
set -uo pipefail
cd "${0:A:h}/.."
python="$(command -v /opt/homebrew/bin/python3 || command -v /usr/local/bin/python3)"
players=()
for shard in 0/3 1/3 2/3; do
  "$python" -I Tests/player/test_player.py --shard $shard & players+=($!)
done
swift test --scratch-path build/test; result=$?
for pid in $players; do wait $pid || result=1; done
exit $result
