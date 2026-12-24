"""Exercise account creation and password sign-in on a disposable Android emulator."""

import json
import os
import re
import secrets
import subprocess
import time
import uuid
import xml.etree.ElementTree as ET
from urllib.error import HTTPError
from urllib.request import Request, urlopen

PKG = "org.sankofa.sankofa_connect"
DEFAULT_API_BASE = "https://sankofa-connect-api.onrender.com/api/v1/"
BASE = os.environ.get("ECHO_API_BASE_URL") or DEFAULT_API_BASE
BASE = BASE.rstrip("/") + "/"


def adb(*args):
    result = subprocess.run(["adb", *args], capture_output=True, timeout=25)
    if result.returncode:
        raise RuntimeError("Android test command failed")
    return result.stdout.decode(errors="replace")


def screen():
    filename = "/data/local/tmp/echo-test-screen.xml"
    try:
        if "dumped to" not in adb("shell", "uiautomator", "dump", filename):
            return []
        return list(ET.fromstring(adb("exec-out", "cat", filename)).iter("node"))
    except (RuntimeError, subprocess.TimeoutExpired, ET.ParseError):
        # Slow emulators can temporarily miss a UI hierarchy frame. Let
        # wait_for retry instead of failing the whole connectivity test.
        return []


def wait_for(description, lookup, seconds=180):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        value = lookup(screen())
        if value is not None:
            return value
        time.sleep(1)
    raise RuntimeError(f"Timed out waiting for {description}")


def label(nodes, name):
    return next(
        (n for n in nodes if any(name in n.get(k, "").splitlines() for k in ("text", "content-desc"))), None
    )


def tap(node):
    x1, y1, x2, y2 = map(int, re.findall(r"[0-9]+", node.get("bounds")))
    adb("shell", "input", "tap", str((x1 + x2) // 2), str((y1 + y2) // 2))


def press(name):
    tap(wait_for(name, lambda nodes: label(nodes, name)))


def type_credentials(email, password):
    def field(nodes, index):
        fields = [n for n in nodes if n.get("class") == "android.widget.EditText"]
        return fields[index] if len(fields) > index else None

    tap(wait_for("email field", lambda nodes: field(nodes, 0)))
    adb("shell", "input", "text", email)
    adb("shell", "input", "keyevent", "61")
    adb("shell", "input", "text", password)
    adb("shell", "input", "keyevent", "4")


def cleanup(email, password):
    def post(path, data, token=None):
        headers = {"Content-Type": "application/json"}
        if token:
            headers["Authorization"] = "Bearer " + token
        request = Request(BASE + path, data=json.dumps(data).encode(), headers=headers)
        with urlopen(request, timeout=180) as r:
            return json.loads(r.read() or b"{}")

    try:
        session = post(
            "auth/email/login/",
            {"email": email, "password": password, "device_id": uuid.uuid4().hex, "platform": "android"},
        )
        post("auth/account/deactivate/", {"password": password}, session["access"])
    except HTTPError as error:
        if error.code not in (400, 401, 404):
            print("::warning::Synthetic connectivity-test account cleanup returned an HTTP error.", flush=True)
    except Exception:
        # Cleanup must never replace the actual connectivity-test failure.
        print("::warning::Synthetic connectivity-test account cleanup could not be completed.", flush=True)


def main():
    # Never clear a physical user's app data. Both resets concern only this CI emulator.
    assert adb("shell", "getprop", "ro.kernel.qemu").strip() == "1"
    email = "echo-android-" + uuid.uuid4().hex + "@example.com"
    password = "Qa9." + secrets.token_hex(16)
    try:
        import subprocess as sp

        # Exercise the same website API and account store used by Flutter Web.
        # Print only the stage and status; credentials and tokens stay in this process.
        def website(path, data, token=None):
            headers = ["-H", "Content-Type: application/json"]
            if token:
                headers += ["-H", "Authorization: Bearer " + token]
            result = sp.run(
                [
                    "curl",
                    "-fsS",
                    "--connect-timeout",
                    "20",
                    "--max-time",
                    "180",
                    "--retry",
                    "4",
                    "--retry-all-errors",
                    "--retry-delay",
                    "3",
                    "--retry-max-time",
                    "90",
                    *headers,
                    "--data-binary",
                    "@-",
                    BASE + path,
                ],
                input=json.dumps(data).encode(),
                capture_output=True,
            )
            if result.returncode:
                raise RuntimeError("Website request failed at " + path)
            return json.loads(result.stdout or b"{}")

        identity = {"email": email, "password": password, "device_id": uuid.uuid4().hex, "platform": "web"}
        first = website("auth/email/register/", {**identity, "request_id": str(uuid.uuid4())})
        owner = first["user"]["id"]
        website("auth/logout/", {"refresh": first["refresh"]}, first["access"])
        second = website("auth/email/login/", identity)
        assert second["user"]["id"] == owner
        print("Same account registered, logged out and signed in again via the website API.", flush=True)
        assert "Success" in adb("shell", "pm", "clear", PKG)
        adb("shell", "am", "start", "-W", "-n", PKG + "/.MainActivity")
        press("Skip")
        type_credentials(email, password)
        press("Sign in")
        wait_for("authenticated Chats tab", lambda nodes: label(nodes, "Chats"))
        print("Website-created account reached Chats on the signed Android APK.", flush=True)
    finally:
        cleanup(email, password)


if __name__ == "__main__":
    main()
