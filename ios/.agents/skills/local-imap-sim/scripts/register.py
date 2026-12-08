#!/usr/bin/env python3
"""Drive the Thunderbird iOS onboarding in a booted simulator with idb and register a local IMAP account.

Usage: UDID=<simulator udid> register.py [email] [name] [password] [expected inbox subject]
Needs idb_companion running for the simulator and `idb connect localhost <port>` done once.
Exit code 0 only if the expected subject shows up in the inbox.
"""
import json, os, subprocess, sys, time

U = os.environ["UDID"]
EMAIL, NAME, PASSWORD, SUBJECT = (sys.argv[1:] + [None] * 4)[:4]
EMAIL, NAME = EMAIL or "alice@localhost", NAME or "Alice"
PASSWORD, SUBJECT = PASSWORD or "password", SUBJECT or "Hello from GreenMail"
SCREEN_H = 874


def tree():
    for attempt in range(5):  # the accessibility service sometimes times out while a system alert is up
        try:
            return json.loads(subprocess.check_output(["idb", "ui", "describe-all", "--udid", U], stderr=subprocess.DEVNULL))
        except subprocess.CalledProcessError:
            time.sleep(1)
    sys.exit("idb describe-all keeps failing: is idb_companion running and connected?")


def idb(*args):
    subprocess.check_call(["idb", "ui", *args, "--udid", U], stdout=subprocess.DEVNULL)


def find(pred):
    return next((e for e in tree() if pred(e)), None)


def center(e):
    f = e["frame"]
    return str(int(f["x"] + f["width"] / 2)), str(int(f["y"] + f["height"] / 2))


def onscreen(e):
    f = e["frame"]
    return f["y"] >= 0 and f["y"] + f["height"] <= SCREEN_H - 14


def swipe_up():
    idb("swipe", "--duration", "0.3", "200", "700", "200", "400")
    time.sleep(0.8)


def scrolled(pred):
    e = find(pred)
    for _ in range(6):
        if e and onscreen(e):
            return e
        swipe_up()
        e = find(pred)
    return None


def tap(label, optional=False, prefix=False, scroll=False):
    pred = lambda e: (e.get("AXLabel") or "").startswith(label) if prefix else e.get("AXLabel") == label
    e = scrolled(pred) if scroll else find(pred)
    if not e:
        if optional:
            return False
        sys.exit(f"missing button: {label}")
    idb("tap", *center(e))
    time.sleep(1)
    return True


def field(placeholder, text, clear=False, scroll=False):
    # A password left in the keychain by an earlier run (it survives uninstall) is prefilled as dots.
    def match(e):
        return e.get("role") == "AXTextField" and (
            e.get("AXValue") == placeholder or (placeholder == "Password" and (e.get("AXValue") or "").startswith("•"))
        )

    e = scrolled(match) if scroll else find(match)
    if not e:
        sys.exit(f"missing field: {placeholder}")
    idb("tap", *center(e))
    time.sleep(0.8)
    if clear:  # prefilled ports: backspace and forward-delete
        for _ in range(12):
            idb("key", "42")
            idb("key", "76")
    idb("text", text)
    time.sleep(0.3)
    tap("return", optional=True)  # hide the keyboard so the sheet stops scrolling


tap("Get started")
tap("Continue", optional=True)  # typing-tip popup
tap("Manual Account Setup", scroll=True)
field("your.email@example.com", EMAIL)
field("Pat Example", NAME)
field("imap.example.com", "localhost")
field("993", "3143", clear=True)
field("smtp.example.com", "localhost")
field("587", "3025", clear=True)
# New accounts default to TLS; GreenMail's local ports are plaintext, so both popups must be set to None.
for _ in range(2):
    popup = find(lambda e: e.get("role") == "AXPopUpButton" and "SSL/TLS" in (e.get("AXLabel") or ""))
    if not popup:
        break
    idb("tap", *center(popup))
    time.sleep(0.6)
    tap("None")
    time.sleep(0.4)
tap("Authentication Type,", prefix=True, scroll=True)
tap("Password", scroll=True)
field("Password", PASSWORD, clear=True, scroll=True)
save = find(lambda e: e.get("AXLabel") == "Save")
if save and onscreen(save):
    tap("Save")
else:  # the Save button can be below the visible area; the toolbar's blue check does the same
    idb("tap", "363", "101")
    time.sleep(1)

for _ in range(20):  # wait for the first fetch
    time.sleep(1)
    tap("Not Now", optional=True)  # iOS "Save Password?" prompt
    if find(lambda e: SUBJECT in (e.get("AXLabel") or "")):
        print(f"OK: inbox lists {SUBJECT!r}")
        sys.exit(0)
    err = find(lambda e: e.get("AXLabel") == "Error")
    if err:
        msg = find(lambda e: e.get("role") == "AXStaticText" and e.get("AXLabel") not in ("Error", None))
        sys.exit(f"FAIL: alert: {msg and msg.get('AXLabel')}")
sys.exit(f"FAIL: {SUBJECT!r} not in the inbox")
