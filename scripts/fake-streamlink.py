"""Stands in for streamlink in simulate.sh, which puts LIVE, OFFLINE and DROP in front of this text.

The stream starts with the first playback, ends after LIVE seconds and comes back OFFLINE seconds later.
"""
import json
import os
import subprocess
import sys
import time

folder = os.path.dirname(os.path.abspath(__file__))
start_file = os.path.join(folder, "start")
time.sleep(1)  # about as slow as the real one
playing = "--json" not in sys.argv

if os.path.exists(start_file):
    with open(start_file) as f:
        elapsed = time.time() - float(f.read())
else:
    elapsed = 0
    if playing:
        with open(start_file, "w") as f:
            f.write(str(time.time()))

if LIVE <= elapsed < LIVE + OFFLINE:
    error = "No playable streams found on this URL: " + sys.argv[-1 if not playing else -2]
    if DROP:
        error = "Unable to open URL: the simulated connection is down"
    if playing:
        sys.exit("error: " + error)
    print(json.dumps({"error": error}))
    sys.exit(1)

if not playing:
    print(json.dumps({"metadata": {"author": "Simulation", "title": "The stream ends and comes back"},
                      "streams": {"720p60": {}, "480p": {}, "best": {}, "worst": {}}}))
    sys.exit()

is_back = elapsed >= LIVE
picture = "testsrc=size=1280x720:rate=30" if is_back else "testsrc2=size=1280x720:rate=30"
length = [] if is_back else ["-t", str(LIVE - elapsed)]
sys.exit(subprocess.run(
    [os.path.join(folder, "ffmpeg"), "-hide_banner", "-loglevel", "error", "-nostats",
     "-re", "-f", "lavfi", "-i", picture, "-re", "-f", "lavfi", "-i", "sine=frequency=330,volume=0.05", *length,
     "-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p", "-g", "30", "-c:a", "aac", "-f", "mpegts", "pipe:1"],
    stdin=subprocess.DEVNULL).returncode)
