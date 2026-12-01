"""Download an APK and install it on the target Android emulator with adb.

Download policy and code are reused from the sibling url-download and gitlab-artifacts plugins.
The manifest declares no "apps" capability, so Baguette does not install anything itself:
this plugin runs adb and reports {"ok": true} when the install succeeds.
"""

import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import zipfile


ROOT = Path(__file__).resolve().parents[1]
PLUGINS = ROOT.parent
FAILURE = "Invalid Android install request or host configuration"
COMMANDS = {"android-install:install-url": "url", "android-install:install-gitlab": "gitlab"}


def load_module(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    sys.path.insert(0, str(path.parent))
    try:
        spec.loader.exec_module(module)
    finally:
        sys.path.remove(str(path.parent))
    return module


def load_json(path):
    with path.open(encoding="utf-8") as file:
        return json.load(file)


def progress(workspace, artifact, phase, **extra):
    artifact.atomic_json(workspace / "progress.json", {"phase": phase, **extra})


def validate(request, workspace):
    if not isinstance(request, dict) or type(request.get("version")) is not int or request["version"] != 1:
        raise ValueError("Invalid request version; expected integer 1")
    source = COMMANDS.get(request.get("command"))
    if source is None or not isinstance(request.get("udid"), str) or not request["udid"]:
        raise ValueError("Expected android-install:install-url or install-gitlab and a target emulator id")
    if request.get("workspace") != str(workspace):
        raise ValueError("Request workspace does not match BAGUETTE_RUN_DIR")
    return source


def download_url(request, workspace, env, context, secrets):
    plugin = load_module("url_download", PLUGINS / "url-download" / "bin" / "download.py")
    config = load_json(PLUGINS / "url-download" / "config.json")
    secrets.extend(plugin.invocation_secrets(request, env))
    url, headers, limits, _ = plugin.policy({**request, "command": "url-download:install"}, config, workspace)
    context["downloadURL"] = url
    path, _, _ = plugin.download_archive(url, headers, config, limits, workspace, context, secrets)
    return path


def download_gitlab(request, workspace, env, context):
    plugin = load_module("gitlab_artifacts", PLUGINS / "gitlab-artifacts" / "bin" / "download.py")
    config = plugin.load_config(PLUGINS / "gitlab-artifacts" / "config.json")
    host, project, job, limit, *_ = plugin.policy({**request, "command": "gitlab-artifacts:install"},
                                                  config, env, workspace)
    if isinstance(project, str):
        project = plugin.resolve_project(workspace, host, project, env)
        if config["projectIds"] != "*" and project not in config["projectIds"]:
            raise ValueError(f"Unapproved project: resolved numeric project ID {project} is not in the host allowlist")
    context.update({"project": project, "job": job})
    return plugin.download_archive(workspace, host, project, job, limit, env)


def select_apk(path, workspace, apk_path, artifact):
    """A downloaded APK is used as-is; from a ZIP artifact, exactly one .apk (or the configured one) is extracted."""
    with zipfile.ZipFile(path, allowZip64=True) as archive:
        names = archive.namelist()
        if "AndroidManifest.xml" in names:
            apk = workspace / "app.apk"
            path.replace(apk)
            return apk
        if apk_path is not None:
            candidates = [name for name in names if name == apk_path]
        else:
            candidates = [name for name in names if name.lower().endswith(".apk") and not name.endswith("/")]
        if len(candidates) != 1:
            found = ", ".join(candidates[:10]) or "none"
            raise ValueError(f"Expected exactly one APK in the artifact (found: {found}); configure apkPath")
        artifact.relative_parts(candidates[0])
        apk = workspace / "app.apk"
        with archive.open(candidates[0]) as source, apk.open("xb") as target:
            shutil.copyfileobj(source, target, 1024 * 1024)
    path.unlink(missing_ok=True)
    return apk


def adb_binary(config, env):
    if config.get("adbPath"):
        return config["adbPath"]
    if env.get("ANDROID_HOME"):
        candidate = Path(env["ANDROID_HOME"]) / "platform-tools" / "adb"
        if candidate.exists():
            return str(candidate)
    found = shutil.which("adb", path=env.get("PATH"))
    if not found:
        raise ValueError("adb not found; set adbPath in config.json or ANDROID_HOME in the plugin environment")
    return found


def adb(argv, env, timeout):
    return subprocess.run(argv, stdin=subprocess.DEVNULL, capture_output=True, text=True,
                          env=dict(env), timeout=timeout)


def emulator_serial(adb_path, avd, env):
    """Baguette addresses emulators by AVD name; adb by serial (emulator-5554)."""
    listing = adb([adb_path, "devices"], env, 30)
    if listing.returncode != 0:
        raise ValueError(f"adb devices failed: {listing.stderr.strip()}")
    for line in listing.stdout.splitlines()[1:]:
        parts = line.split()
        if len(parts) != 2 or not parts[0].startswith("emulator-") or parts[1] != "device":
            continue
        name = adb([adb_path, "-s", parts[0], "emu", "avd", "name"], env, 30)
        if name.returncode == 0 and name.stdout.splitlines()[:1] == [avd]:
            return parts[0]
    raise ValueError(f"No running emulator for AVD {avd!r}; boot the device first")


def install(adb_path, serial, apk, env, timeout):
    result = adb([adb_path, "-s", serial, "install", "-r", "-g", str(apk)], env, timeout)
    output = (result.stdout + "\n" + result.stderr).strip()
    if result.returncode != 0 or "Success" not in result.stdout:
        raise ValueError(f"adb install failed (exit {result.returncode}):\n{output}")


def run(request, config, env, artifact):
    workspace = Path(env["BAGUETTE_RUN_DIR"])
    context, secrets, message = {"workspace": str(workspace)}, [], FAILURE
    try:
        if not workspace.is_absolute() or workspace.is_symlink() or not workspace.is_dir():
            raise ValueError("Invalid workspace")
        source = validate(request, workspace)
        timeout = config.get("installTimeoutSeconds", 900)
        if type(timeout) is not int or timeout <= 0:
            raise ValueError("installTimeoutSeconds must be a positive integer")
        adb_path = adb_binary(config, env)
        serial = emulator_serial(adb_path, request["udid"], env)
        context["serial"] = serial
        message = "APK download failed."
        path = (download_url(request, workspace, env, context, secrets) if source == "url"
                else download_gitlab(request, workspace, env, context))
        message = "APK selection failed. Check the artifact contents or apkPath."
        apk = select_apk(path, workspace, config.get("apkPath"), artifact)
        message = "APK installation failed."
        progress(workspace, artifact, "installing")
        install(adb_path, serial, apk, env, timeout)
        progress(workspace, artifact, "installed")
        result = {"ok": True}
    except Exception as error:
        result = artifact.failure(message, error, context, secrets)
    artifact.atomic_json(workspace / "result.json", result)
    return result


def main():
    artifact = load_module("artifact", PLUGINS / "url-download" / "bin" / "artifact.py")
    request = None
    try:
        request = json.load(sys.stdin)
        run(request, load_json(ROOT / "config.json"), os.environ, artifact)
        return 0
    except Exception as error:
        result = artifact.failure(FAILURE, error, {}, [])
        workspace = Path(os.environ.get("BAGUETTE_RUN_DIR", ""))
        if workspace.is_absolute() and workspace.is_dir() and not workspace.is_symlink():
            artifact.atomic_json(workspace / "result.json", result)
            return 0
        print(result["message"], file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())
