import http.server
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import threading
import unittest
import zipfile


SOURCE = Path(__file__).resolve().parents[2]


def _apk_bytes():
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w") as archive:
        archive.writestr("AndroidManifest.xml", "manifest")
        archive.writestr("classes.dex", "dex")
    return buffer.getvalue()


def zip_of(entries):
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w") as archive:
        for name, data in entries.items():
            archive.writestr(name, data)
    return buffer.getvalue()


APK = None


def apk_bytes():
    global APK
    APK = APK or _apk_bytes()
    return APK


FAKE_ADB = """#!/usr/bin/env python3
import json, os, sys
log = os.environ["FAKE_ADB_LOG"]
with open(log, "a") as f: f.write(json.dumps(sys.argv[1:]) + "\\n")
args = sys.argv[1:]
if args == ["devices"]:
    print("List of devices attached\\nemulator-5554\\tdevice\\nemulator-5556\\tdevice\\nemulator-5558\\toffline")
elif args[2:] == ["emu", "avd", "name"]:
    print({"emulator-5554": "Other_AVD", "emulator-5556": "Pixel_API35"}[args[1]]); print("OK")
elif args[2] == "install":
    if os.environ.get("FAKE_ADB_FAIL"):
        print("Failure [INSTALL_FAILED_NO_MATCHING_ABIS]"); sys.exit(1)
    with open(args[-1], "rb") as f: data = f.read()
    with open(log + ".apk", "wb") as f: f.write(data)
    print("Performing Streamed Install\\nSuccess")
else:
    sys.exit(2)
"""


class Server(http.server.BaseHTTPRequestHandler):
    routes = {}

    def do_GET(self):
        body = self.routes.get(self.path)
        if body is None:
            self.send_response(404); self.end_headers(); return
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


class InstallTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Server)
        threading.Thread(target=cls.server.serve_forever, daemon=True).start()
        cls.base = f"http://127.0.0.1:{cls.server.server_address[1]}"

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.plugins = self.tmp / "plugins"
        shutil.copytree(SOURCE, self.plugins, ignore=shutil.ignore_patterns("tests", "__pycache__"))
        config = self.plugins / "url-download" / "config.json"
        url_config = json.loads(config.read_text())
        url_config.update({"allowedHosts": ["127.0.0.1"], "allowHTTP": True, "maxArchiveBytes": 10_000_000})
        config.write_text(json.dumps(url_config))
        self.adb = self.tmp / "adb"
        self.adb.write_text(FAKE_ADB)
        self.adb.chmod(0o755)
        android = self.plugins / "android-install" / "config.json"
        android_config = json.loads(android.read_text())
        android_config["adbPath"] = str(self.adb)
        android.write_text(json.dumps(android_config))
        self.workspace = self.tmp / "run"
        self.workspace.mkdir()
        self.log = self.tmp / "adb.log"

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def run_plugin(self, args, command="android-install:install-url", udid="Pixel_API35", **env):
        request = {"version": 1, "command": command, "udid": udid, "workspace": str(self.workspace), "args": args}
        environment = {"PATH": os.environ["PATH"], "BAGUETTE_RUN_DIR": str(self.workspace),
                       "FAKE_ADB_LOG": str(self.log), **env}
        process = subprocess.run([sys.executable, str(self.plugins / "android-install" / "bin" / "install.py")],
                                 input=json.dumps(request), capture_output=True, text=True, env=environment, timeout=60)
        self.assertEqual(process.returncode, 0, process.stderr)
        return json.loads((self.workspace / "result.json").read_text())

    def adb_calls(self):
        return [json.loads(line) for line in self.log.read_text().splitlines()]

    def test_installs_apk_from_url_on_the_matching_emulator(self):
        Server.routes["/app.apk"] = apk_bytes()
        result = self.run_plugin({"url": self.base + "/app.apk"})
        self.assertEqual(result, {"ok": True})
        install = self.adb_calls()[-1]
        self.assertEqual(install[:5], ["-s", "emulator-5556", "install", "-r", "-g"])
        self.assertEqual(Path(str(self.log) + ".apk").read_bytes(), apk_bytes())
        self.assertEqual(json.loads((self.workspace / "progress.json").read_text())["phase"], "installed")

    def test_extracts_the_single_apk_from_a_zip_artifact(self):
        Server.routes["/build.zip"] = zip_of({"outputs/apk/debug/app-debug.apk": apk_bytes(), "README": "x"})
        self.assertEqual(self.run_plugin({"url": self.base + "/build.zip"}), {"ok": True})
        self.assertEqual(Path(str(self.log) + ".apk").read_bytes(), apk_bytes())

    def test_rejects_zip_with_several_apks(self):
        Server.routes["/many.zip"] = zip_of({"a.apk": apk_bytes(), "b.apk": apk_bytes()})
        result = self.run_plugin({"url": self.base + "/many.zip"})
        self.assertFalse(result["ok"])
        self.assertIn("exactly one APK", result["message"])

    def test_reports_adb_install_failure(self):
        Server.routes["/app.apk"] = apk_bytes()
        result = self.run_plugin({"url": self.base + "/app.apk"}, FAKE_ADB_FAIL="1")
        self.assertFalse(result["ok"])
        self.assertIn("INSTALL_FAILED_NO_MATCHING_ABIS", result["message"])

    def test_fails_before_download_when_emulator_is_not_running(self):
        Server.routes["/app.apk"] = apk_bytes()
        result = self.run_plugin({"url": self.base + "/app.apk"}, udid="Missing_AVD")
        self.assertFalse(result["ok"])
        self.assertIn("No running emulator", result["message"])
        self.assertFalse(any(call[2:3] == ["install"] for call in self.adb_calls()))

    def test_applies_url_download_host_policy(self):
        result = self.run_plugin({"url": "https://evil.example/app.apk"})
        self.assertFalse(result["ok"])
        self.assertIn("Unapproved download host", result["message"])

    def test_rejects_unknown_command(self):
        result = self.run_plugin({"url": self.base + "/app.apk"}, command="url-download:install")
        self.assertFalse(result["ok"])

    def test_gitlab_requires_gitlab_environment(self):
        result = self.run_plugin({"projectId": 1, "jobId": 2}, command="android-install:install-gitlab")
        self.assertFalse(result["ok"])
        self.assertIn("GITLAB_HOST", result["message"])


if __name__ == "__main__":
    unittest.main()
