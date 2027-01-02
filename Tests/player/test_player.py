"""Tests for the bundled player script with stand-ins for streamlink, ffmpeg and IINA.

Run: python3 -I Tests/player/test_player.py
"""
import json
import os
import signal
import subprocess
import sys
import tempfile
import time
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SCRIPT = os.path.join(ROOT, "Resources", "safari-to-iina-player")

# Runs the real script with short delays.
WRAPPER = """
import importlib.machinery, importlib.util, json, os, sys
sys.dont_write_bytecode = True
loader = importlib.machinery.SourceFileLoader("player", sys.argv[1])
module = importlib.util.module_from_spec(importlib.util.spec_from_loader("player", loader))
loader.exec_module(module)
module.POLL = 0.1
module.RETRY_DELAYS = json.loads(os.environ.get("TEST_DELAYS", "[0.1, 0.1, 0.1]"))
module.TROUBLE_AFTER = float(os.environ.get("TEST_TROUBLE", 10))
module.HOLD_FRESH = float(os.environ.get("TEST_FRESH", 8))
module.MANUAL_PAUSE = float(os.environ.get("TEST_PAUSE", 0.3))
sys.argv = sys.argv[1:]
module.main()
"""

# Each run takes the next step of the plan: "data SECONDS", "offline", "network", "silent",
# "data SECONDS hang" (stays connected without data) or "ad SECONDS hang" (the same in an ad break).
STREAMLINK = """
import os, sys, time
d = os.environ["FAKE_DIR"]
with open(d + "/streamlink.runs", "a") as f: f.write(f"{os.getpid()}\\n")
run = len(open(d + "/streamlink.runs").readlines()) - 1
plan = open(d + "/plan").read().split(",")
step = plan[min(run, len(plan) - 1)].split()
if step[0] == "offline":
    print("error: No playable streams found on this URL: x", file=sys.stderr)
    sys.exit(1)
if step[0] == "network":
    print("error: Unable to open URL: x", file=sys.stderr)
    sys.exit(1)
if os.path.exists(d + "/opening"):
    print("[cli][info] Opening stream: 160p30 (hls)", file=sys.stderr, flush=True); time.sleep(0.3)
if step[0] == "ad":
    print("[plugins.twitch][info] Detected advertisement break of 30 seconds", file=sys.stderr, flush=True)
if step[0] == "silent":
    time.sleep(60)
end = time.time() + float(step[1])
while time.time() < end:
    sys.stdout.buffer.write(b"x" * 1000); sys.stdout.buffer.flush(); time.sleep(0.02)
if step[-1] == "hang":
    time.sleep(60)
"""

FFMPEG = """
import os, sys
with open(os.environ["FAKE_DIR"] + "/ffmpeg.runs", "a") as f: f.write(f"{os.getpid()}\\n")
while data := os.read(0, 65536):
    os.write(1, data)
"""

# Answers mpv's IPC, plays stdin and "closes its window" when the file "close" appears.
IINA = """
import json, os, socket, sys, threading, time
d = os.environ["FAKE_DIR"]
json.dump({"args": sys.argv[1:], "sid": os.getsid(0), "pid": os.getpid()}, open(d + "/iina.json", "w"))
print("noise on stdout", flush=True)
if os.path.exists(d + "/iina-child"):
    import subprocess
    child = subprocess.Popen(["/bin/sleep", "60"], process_group=0)
    with open(d + "/iina.tmp", "w") as f: f.write(str(child.pid))
    os.rename(d + "/iina.tmp", d + "/iina.child")
if os.path.exists(d + "/iina-broken"): sys.exit(1)
state = {"time-pos": None, "pause": False, "speed": 1, "paused-for-cache": False,
         "demuxer-cache-duration": 0, "pid": os.getpid(), "eof-reached": os.path.exists(d + "/false-eof"), "idle-active": False}
last = 0
def read():
    global last
    while data := os.read(0, 65536):
        state["time-pos"] = (state["time-pos"] or 0) + len(data)
        last = time.time()
    open(d + "/iina.eof", "w").close()
threading.Thread(target=read, daemon=True).start()
def serve(c):
    for line in c.makefile("rb"):
        r = json.loads(line); cmd = r["command"]
        state["demuxer-cache-duration"] = 5 if time.time() - last < 0.3 or os.path.exists(d + "/buffered") else 0
        if cmd[0] == "loadfile":
            state["eof-reached"] = False
            open(d + "/reloaded", "w").close()
        c.sendall(json.dumps({"request_id": r["request_id"], "error": "success", "data": state.get(cmd[1])}).encode() + b"\\n")
path = next(a.split("=", 1)[1] for a in sys.argv if a.startswith("--mpv-input-ipc-server="))
s = socket.socket(socket.AF_UNIX); s.bind(path); s.listen()
def accept():
    while True: threading.Thread(target=serve, args=(s.accept()[0],), daemon=True).start()
threading.Thread(target=accept, daemon=True).start()
while not os.path.exists(d + "/close"): time.sleep(0.05)
os._exit(0)
"""


class Session:
    def __init__(self, plan, live=False, hold=False, chat_url="https://www.twitch.tv/a", files=(), env=None):
        self.temp = tempfile.TemporaryDirectory(prefix="t", dir=os.environ.get("TMPDIR"))
        self.dir = self.temp.name
        self.write("plan", plan)
        for name in files:
            self.write(name, "")
        for name, code in (("streamlink", STREAMLINK), ("ffmpeg", FFMPEG), ("iina-cli", IINA)):
            self.write(name, f"#!{sys.executable} -I\n{code}")
            os.chmod(self.path(name), 0o755)
        self.log = open(self.path("log"), "w")
        self.process = subprocess.Popen(
            [sys.executable, "-I", "-c", WRAPPER, SCRIPT, *(["--live"] if live else []),
             *(["--hold"] if hold else []),
             f"--streamlink={self.path('streamlink')}", f"--ffmpeg={self.path('ffmpeg')}",
             f"--iina-cli={self.path('iina-cli')}", f"--mpv-log={self.path('mpv.log')}",
             f"--chat-url={chat_url}", "--title=-A title", "--geometry=x70%", "https://www.twitch.tv/a?x=1,2", "720p60"],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=self.log, text=True,
            env={**os.environ, "FAKE_DIR": self.dir, "TMPDIR": self.dir, **(env or {})})

    def path(self, name):
        return os.path.join(self.dir, name)

    def write(self, name, text):
        with open(self.path(name), "w") as f:
            f.write(text)

    def wait_for(self, condition, what, timeout=15):
        end = time.time() + timeout
        while not condition():
            if time.time() > end or self.process.poll() is not None:
                raise AssertionError(f"did not happen: {what}, see {self.log_text()}")
            time.sleep(0.03)

    def log_text(self):
        with open(self.path("log")) as f:
            return f.read()

    def send(self, command):
        self.process.stdin.write(command + "\n")
        self.process.stdin.flush()

    def exists(self, name):
        return os.path.exists(self.path(name))

    def runs(self, name):
        """Process ids of every start of a stand-in."""
        if not self.exists(name + ".runs"):
            return []
        with open(self.path(name + ".runs")) as f:
            return [int(x) for x in f]

    def finish(self):
        """Wait for the script and return its events."""
        out, _ = self.process.communicate(timeout=20)
        self.log.close()
        return [json.loads(line) for line in out.splitlines()]

    def iina(self):
        with open(self.path("iina.json")) as f:
            return json.load(f)


def alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False


class PlayerTests(unittest.TestCase):
    def session(self, *args, **kwargs):
        s = Session(*args, **kwargs)
        self.addCleanup(s.temp.cleanup)
        self.addCleanup(lambda: s.write("close", ""))
        return s

    def assert_nothing_left(self, s):
        for pid in s.runs("streamlink") + s.runs("ffmpeg"):
            self.assertFalse(alive(pid), f"process {pid} is still there")

    def names(self, events):
        return [e["event"] for e in events]

    def test_offline_channel_fails_without_opening_iina(self):
        s = self.session("offline", live=True)
        events = s.finish()
        self.assertEqual(self.names(events), ["failed"])
        self.assertEqual(events[0]["source"], "stream")
        self.assertIn("No playable streams found", events[0]["error"])
        self.assertFalse(s.exists("iina.json"))
        self.assertEqual(len(s.runs("streamlink")), 1)

    def test_hold_waits_for_the_app(self):
        s = self.session("data 30", hold=True)
        self.wait_for_event(s, "ready")
        time.sleep(0.5)
        self.assertFalse(s.exists("iina.json"))
        s.send("open")
        self.wait_for_event(s, "opened")
        self.assertEqual(len(s.runs("streamlink")), 1)
        s.write("close", "")
        self.assertEqual(self.names(s.finish()), ["ready", "started", "opened", "closed"])
        self.assert_nothing_left(s)

    def test_tells_the_quality_until_iina_opens(self):
        s = self.session("data 0.5,data 30", live=True, files=["opening"])
        s.wait_for(lambda: len(s.runs("streamlink")) == 2, "a second run")
        time.sleep(0.5)
        s.write("close", "")
        events = s.finish()
        self.assertEqual(events[0], {"event": "quality", "name": "160p30"})
        self.assertEqual(self.names(events).count("quality"), 1)

    def test_cancel_while_iina_opens(self):
        s = self.session("data 30", live=True, files=["iina-child"])
        s.wait_for(lambda: s.exists("iina.child"), "IINA with a child")
        self.wait_for_event(s, "started")
        with open(s.path("iina.child")) as f:
            child = int(f.read())
        player = s.iina()["pid"]
        s.process.send_signal(signal.SIGUSR1)
        s.finish()
        self.assertFalse(alive(player))
        self.assertFalse(alive(child), "iina-cli starts IINA in another process group")
        self.assert_nothing_left(s)

    def test_long_hold_loads_the_stream_anew(self):
        s = self.session("data 30", hold=True, env={"TEST_FRESH": "0.3"})
        self.wait_for_event(s, "ready")
        time.sleep(0.6)
        s.send("open")
        self.wait_for_event(s, "opened")
        self.assertEqual(len(s.runs("streamlink")), 2)
        s.write("close", "")
        self.assertEqual(self.names(s.finish()), ["ready", "started", "opened", "closed"])
        self.assert_nothing_left(s)

    def test_held_stream_that_is_gone_afterwards_fails(self):
        s = self.session("data 30,offline", hold=True, env={"TEST_FRESH": "0.3"})
        self.wait_for_event(s, "ready")
        time.sleep(0.6)
        s.send("open")
        self.assertEqual(self.names(s.finish()), ["ready", "failed"])
        self.assertFalse(s.exists("iina.json"))

    def test_hold_ends_without_the_app(self):
        s = self.session("data 30", hold=True)
        self.wait_for_event(s, "ready")
        s.process.stdin.close()
        s.process.stdin = None
        self.assertEqual(self.names(s.finish()), ["ready"])
        self.assertFalse(s.exists("iina.json"))
        self.assert_nothing_left(s)

    def test_live_stream_reconnects_in_the_same_window(self):
        s = self.session("data 1,network,data 30", live=True)
        s.wait_for(lambda: len(s.runs("streamlink")) == 3, "third connection")
        time.sleep(0.5)
        self.assertFalse(s.exists("iina.eof"))
        s.write("close", "")
        self.assertEqual(self.names(s.finish()), ["started", "opened", "closed"])
        self.assert_nothing_left(s)

    def wait_for_event(self, s, event, count=1):
        s.wait_for(lambda: s.log_text().count("event: " + event) == count, f"{event} x{count}")

    def test_offline_answer_ends_a_live_stream_at_once(self):
        s = self.session("data 1,offline", live=True)
        self.wait_for_event(s, "ended")
        self.assertEqual(len(s.runs("streamlink")), 2)
        time.sleep(0.5)     # no more requests, and the player still waits
        self.assertEqual(len(s.runs("streamlink")), 2)
        self.assertFalse(s.exists("iina.eof"))
        s.send("stop")
        s.wait_for(lambda: s.exists("iina.eof"), "end of the pipe")
        s.write("close", "")
        events = s.finish()
        self.assertEqual(self.names(events), ["started", "opened", "ended", "closed"])
        self.assertIn("No playable streams found", events[2]["error"])

    def test_end_is_reported_after_the_buffer_is_shown(self):
        s = self.session("data 1,offline", live=True, files=["buffered"])
        s.wait_for(lambda: "waiting until the player has shown" in s.log_text(), "end of the stream")
        time.sleep(1)
        self.assertNotIn("event: ended", s.log_text())
        os.remove(s.path("buffered"))
        self.wait_for_event(s, "ended")
        s.write("close", "")
        self.assertEqual(self.names(s.finish()), ["started", "opened", "ended", "closed"])

    def test_network_errors_use_all_attempts(self):
        s = self.session("data 1,network", live=True)
        self.wait_for_event(s, "ended")
        self.assertEqual(len(s.runs("streamlink")), 4)
        s.write("close", "")
        events = s.finish()
        self.assertEqual(self.names(events), ["started", "opened", "ended", "closed"])
        self.assertIn("Unable to open URL", events[2]["error"])

    def test_trouble_is_reported_until_the_picture_moves(self):
        s = self.session("data 1,network,network,data 30", live=True,
                         env={"TEST_TROUBLE": "0.5", "TEST_DELAYS": "[1, 1, 20, 1]"})
        s.wait_for(lambda: "'attempt': 3, 'total': 4" in s.log_text(), "long pause")
        time.sleep(0.4)
        s.send("retry")     # otherwise the test would take 20 s
        self.wait_for_event(s, "moving")
        s.write("close", "")
        events = s.finish()
        names = self.names(events)
        self.assertEqual(names[:3] + names[-2:], ["started", "opened", "trouble", "moving", "closed"])
        phases = [e["phase"] for e in events if e["event"] == "trouble"]
        self.assertIn("connecting", phases)
        self.assertEqual(phases[-2:], ["retry", "connecting"])
        self.assertNotIn("ended", names)

    def test_stop_ends_the_attempts(self):
        # Once during a pause, once while connected without data.
        paused = self.session("data 1,network", live=True, env={"TEST_TROUBLE": "0.5", "TEST_DELAYS": "[20, 20]"})
        silent = self.session("data 1 hang", live=True, env={"TEST_TROUBLE": "0.5"})
        for s in (paused, silent):
            self.wait_for_event(s, "trouble")
            s.send("stop")
        for s in (paused, silent):
            s.wait_for(lambda s=s: s.exists("iina.eof"), "end of the pipe")
            self.assertIsNone(s.process.poll())     # the window is still open
            self.assertEqual(len(s.runs("streamlink")), 1)
            self.assert_nothing_left(s)
            s.write("close", "")
            self.assertEqual(self.names(s.finish()), ["started", "opened", "trouble", "closed"])

    def test_late_stop_does_not_affect_the_next_trouble(self):
        s = self.session("data 1,data 2,data 30", live=True,
                         env={"TEST_TROUBLE": "0.5", "TEST_DELAYS": "[1.5, 1.5, 1.5]"})
        self.wait_for_event(s, "moving")
        s.send("stop")      # clicked just as the picture came back
        self.wait_for_event(s, "moving", 2)
        self.assertFalse(s.exists("iina.eof"))
        s.write("close", "")
        self.assertNotIn("ended", self.names(s.finish()))

    def test_late_stop_does_not_answer_the_end(self):
        s = self.session("data 1,data 2,offline", live=True,
                         env={"TEST_TROUBLE": "0.5", "TEST_DELAYS": "[1.5, 0.1]"})
        self.wait_for_event(s, "moving")
        s.send("stop")
        self.wait_for_event(s, "ended")
        time.sleep(0.6)
        self.assertFalse(s.exists("iina.eof"))      # still waits for the app's answer
        s.write("close", "")
        self.assertEqual(self.names(s.finish())[-2:], ["ended", "closed"])

    def test_stop_before_the_end_is_reported(self):
        s = self.session("data 1,offline", live=True, files=["buffered"])
        s.wait_for(lambda: "waiting until the player has shown" in s.log_text(), "end of the stream")
        s.send("stop")
        s.wait_for(lambda: s.exists("iina.eof"), "end of the pipe")
        os.remove(s.path("buffered"))
        time.sleep(0.6)
        self.assertIsNone(s.process.poll())     # the window is still open
        s.write("close", "")
        self.assertEqual(self.names(s.finish()), ["started", "opened", "closed"])

    def test_early_retry_starts_after_the_pause(self):
        s = self.session("data 1,data 30", live=True,
                         env={"TEST_TROUBLE": "0.5", "TEST_DELAYS": "[60]", "TEST_PAUSE": "3"})
        self.wait_for_event(s, "trouble")
        s.send("retry")
        time.sleep(0.6)
        self.assertEqual(len(s.runs("streamlink")), 1)      # the pause is kept
        self.wait_for_event(s, "moving")
        s.write("close", "")
        self.assertEqual(self.names(s.finish())[-2:], ["moving", "closed"])

    def test_silence_is_trouble_but_an_ad_break_is_not(self):
        silent = self.session("data 1 hang", live=True, env={"TEST_TROUBLE": "0.5"})
        ad = self.session("ad 1 hang", live=True, env={"TEST_TROUBLE": "0.5"})
        self.wait_for_event(silent, "trouble")
        time.sleep(1.5)
        self.assertNotIn("event: trouble", ad.log_text())
        for s in (silent, ad):
            s.write("close", "")
        self.assertEqual(silent.finish()[2], {"event": "trouble", "phase": "no_data"})
        self.assertEqual(self.names(ad.finish()), ["started", "opened", "closed"])

    def test_resume_continues_in_the_same_window(self):
        s = self.session("data 1,offline,offline,data 30", live=True)
        self.wait_for_event(s, "ended")
        s.send("resume")    # too early: still offline
        self.wait_for_event(s, "ended", 2)
        s.send("resume")
        s.wait_for(lambda: len(s.runs("ffmpeg")) == 4, "new connection")
        time.sleep(0.5)
        self.assertFalse(s.exists("iina.eof"))
        self.assertIsNone(s.process.poll())
        s.write("close", "")
        self.assertEqual(self.names(s.finish()), ["started", "opened", "ended", "ended", "closed"])
        self.assert_nothing_left(s)

    def test_without_the_app_a_finished_stream_stops(self):
        s = self.session("data 1,offline", live=True)
        s.process.stdin.close()
        s.process.stdin = None
        s.wait_for(lambda: s.exists("iina.eof"), "end of the pipe")
        s.write("close", "")
        self.assertEqual(self.names(s.finish()), ["started", "opened", "ended", "closed"])

    def test_recording_ends_quietly(self):
        s = self.session("data 1")
        s.wait_for(lambda: s.exists("iina.eof"), "end of the pipe")
        s.write("close", "")
        self.assertEqual(self.names(s.finish()), ["started", "opened", "closed"])
        self.assertEqual(len(s.runs("streamlink")), 1)

    def test_false_end_of_stream_reloads(self):
        s = self.session("data 30", live=True, files=["false-eof"])
        s.wait_for(lambda: s.exists("reloaded"), "reload")
        s.write("close", "")
        self.assertEqual(self.names(s.finish()), ["started", "opened", "closed"])
        self.assert_nothing_left(s)

    def test_two_sessions_are_independent(self):
        a, b = self.session("data 30", live=True), self.session("data 30", live=True)
        for s in (a, b):
            s.wait_for(lambda s=s: "event: opened" in s.log_text(), "IINA")
        a.write("close", "")
        self.assertEqual(self.names(a.finish()), ["started", "opened", "closed"])
        self.assert_nothing_left(a)
        self.assertIsNone(b.process.poll())
        self.assertTrue(alive(b.runs("streamlink")[0]))
        b.write("close", "")
        self.assertEqual(self.names(b.finish()), ["started", "opened", "closed"])
        self.assert_nothing_left(b)

    def test_iina_arguments(self):
        s = self.session("data 30", chat_url="https://www.twitch.tv/clean")
        s.wait_for(lambda: "event: opened" in s.log_text(), "IINA")
        s.write("close", "")
        events = s.finish()
        info = s.iina()
        self.assertEqual(events[1], {"event": "opened", "pid": info["pid"]})
        self.assertIn("--mpv-geometry=x70%", info["args"])
        self.assertIn("--mpv-script-opts=iina-stream-chat-url=https://www.twitch.tv/clean", info["args"])
        self.assertIn("--mpv-force-media-title=-A title", info["args"])
        self.assertIn(f"--mpv-log-file={s.path('mpv.log')}", info["args"])
        self.assertNotEqual(info["sid"], os.getsid(0))

    def test_broken_iina_is_reported(self):
        events = self.session("data 30", files=["iina-broken"]).finish()
        self.assertEqual(self.names(events), ["started", "failed"])
        self.assertEqual(events[1]["source"], "iina")

    def test_cancel_before_data_leaves_nothing(self):
        s = self.session("silent", live=True)
        s.wait_for(lambda: s.runs("streamlink") and s.runs("ffmpeg"), "processes")
        s.process.send_signal(signal.SIGTERM)
        self.assertEqual(s.finish(), [])
        self.assertFalse(s.exists("iina.json"))
        self.assert_nothing_left(s)

    def test_never_uses_the_system_stub(self):
        with open(SCRIPT) as f:
            header = f.read().split('"""')[0]
        code = [line for line in header.splitlines() if not line.startswith("#")]
        self.assertNotIn("/usr/bin/python3", "\n".join(code))


if __name__ == "__main__":
    if sys.argv[1:2] == ["--shard"]:    # "--shard 0/3": every third test, starting with the first
        index, count = map(int, sys.argv[2].split("/"))
        names = unittest.defaultTestLoader.getTestCaseNames(PlayerTests)[index::count]
        sys.argv[1:] = [f"PlayerTests.{name}" for name in names]
    unittest.main()
