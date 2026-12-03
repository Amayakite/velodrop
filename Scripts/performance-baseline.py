"""Measure an isolated VeloDrop.app on macOS. Run with python3 and the app path."""
import hashlib
import http.server
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import threading
import time
import uuid

SIZE = 128 * 1024 * 1024
BLOCK = bytes(64 * 1024)


class Fixture(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        match = re.fullmatch(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
        first = int(match[1]) if match else 0
        last = int(match[2]) if match and match[2] else SIZE - 1
        self.send_response(206 if match else 200)
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(last - first + 1))
        if match:
            self.send_header("Content-Range", f"bytes {first}-{last}/{SIZE}")
        self.end_headers()
        for offset in range(first, last + 1, len(BLOCK)):
            try:
                self.wfile.write(BLOCK[:min(len(BLOCK), last + 1 - offset)])
            except (BrokenPipeError, ConnectionResetError):
                return  # aria2 can split an open range across more connections
            time.sleep(0.015)

    def log_message(self, *args):
        pass


def sample(app, desktop_pid):
    # aria2 changes its process title. Identify the engine by its parent PID.
    rows = subprocess.check_output(["ps", "-axo", "pid=,ppid=,rss=,comm="], text=True)
    usage = dict.fromkeys(["MacOS/VeloDrop", "Helpers/aria2c", "Helpers/VeloBridge", "Helpers/VeloDropCLI"], 0)
    for row in rows.splitlines():
        pid, parent, rss, path = row.strip().split(None, 3)
        if int(pid) == desktop_pid:
            usage["MacOS/VeloDrop"] = int(rss)
        elif int(parent) == desktop_pid and path.endswith("/aria2c"):
            usage["Helpers/aria2c"] += int(rss)
        else:
            for helper in ["Helpers/VeloBridge", "Helpers/VeloDropCLI"]:
                if path == str(app / "Contents" / helper):
                    usage[helper] += int(rss)
    return usage


def main(app_path):
    with tempfile.TemporaryDirectory(prefix="vd-benchmark-") as folder:
        root = Path(folder).resolve()
        app = root / "Baseline.app"
        subprocess.run(["ditto", app_path, app], check=True)
        identifier = "com.amayakite.velodrop.benchmark-" + str(uuid.uuid4())
        subprocess.run(["plutil", "-replace", "CFBundleIdentifier", "-string", identifier,
                        app / "Contents/Info.plist"], check=True)
        subprocess.run(["codesign", "--force", "--sign", "-", app], check=True)
        env = dict(os.environ, VELODROP_DATA=str(root / "data"), VELODROP_DESTINATION=str(root / "files"),
                   VELODROP_BACKGROUND_LAUNCH="1")
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Fixture)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        desktop = subprocess.Popen([app / "Contents/MacOS/VeloDrop", "-welcomeCompleted", "YES",
                                    "-showMenuBarIcon", "NO"], env=env)
        cli = None
        try:
            time.sleep(2)
            digest = hashlib.sha256()
            for _ in range(SIZE // len(BLOCK)):
                digest.update(BLOCK)
            url = f"http://127.0.0.1:{server.server_port}/baseline.bin"
            cli = subprocess.Popen([app / "Contents/Helpers/VeloDropCLI", "--no-ui", "--wait", "--sha256",
                                    digest.hexdigest(), url], env=env, stdout=subprocess.PIPE, text=True)
            peak = {}
            published = None
            engine_exit = None
            deadline = time.monotonic() + 120
            while cli.poll() is None:
                if time.monotonic() > deadline:
                    cli.kill()
                    raise TimeoutError("download")
                usage = sample(app, desktop.pid)
                now = time.monotonic()
                if (root / "files/baseline.bin").exists() and published is None:
                    published = now
                if published and not usage["Helpers/aria2c"] and engine_exit is None:
                    engine_exit = now
                if usage["Helpers/aria2c"] and sum(usage.values()) > sum(peak.values()):
                    peak = usage
                time.sleep(0.1)
            assert cli.returncode == 0 and (root / "files/baseline.bin").stat().st_size == SIZE
            assert peak, "No active engine was sampled"
            finished = time.monotonic()
            published = published or finished
            while sample(app, desktop.pid)["Helpers/aria2c"]:
                if time.monotonic() - finished > 30:
                    raise TimeoutError("engine exit")
                time.sleep(0.1)
            print(json.dumps(dict(peak_RSS_KiB=peak, engine_exit_after_publish_seconds=round((engine_exit or time.monotonic())-published, 2))), flush=True)
            time.sleep(600)
            assert desktop.poll() is None
            print(json.dumps(dict(idle_10_min_RSS_KiB=sample(app, desktop.pid))), flush=True)
        finally:
            if cli is not None and cli.poll() is None:
                cli.terminate()
                cli.wait(timeout=10)
            desktop.terminate()
            desktop.wait(timeout=10)
            server.shutdown()
            server.server_close()
            subprocess.run(["defaults", "delete", identifier], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


if __name__ == "__main__":
    main(sys.argv[1])
