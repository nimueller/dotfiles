# pyright: strict
"""The screen-sharing picker of xdg-desktop-portal-hyprland:

  share-picker [--allow-token]

xdg-desktop-portal-hyprland runs it when an app asks to share the screen
(config/hypr/xdph.conf, custom_picker_binary). It passes the windows and
monitors in environment variables and reads the choice from stdout:

  [SELECTION]r/screen:DP-1         a monitor; "r": the app may get a token
  [SELECTION]/window:123456        a window, by the handle it passed in

Nothing on stdout means cancelled.

The picker itself is the overview's process (SharePicker.qml in
config/quickshell/menus/overview.qml), which has the GPU for the windows'
pictures: this script opens it over IPC with the windows and monitors as
JSON, and waits for the file it writes the answer to. When the overview doesn't answer, it
hands over to Hyprland's own picker, hyprland-share-picker. While it
waits, it asks the overview every second whether the picker is still open:
if the overview was restarted or quit meanwhile, the request counts as
cancelled. XDPH runs one picker at a time, so a wait for an answer that
never comes would block every request after it.

Built with writePython3Bin (pkgs/default.nix), so the file has no shebang.
"""

import json
import os
import subprocess
import sys
import time
from dataclasses import asdict, dataclass
from pathlib import Path

FALLBACK_PICKER = "hyprland-share-picker"
ALLOW_TOKEN = "--allow-token"
WINDOW_LIST = "XDPH_WINDOW_SHARING_LIST"
OUTPUT_LIST = "XDPH_OUTPUT_SHARING_LIST"
# XDPH_WINDOW_SHARING_LIST: "<handle>[HC>]<class>[HT>]<title>[HE>]<address>[HA>]" per window
WINDOW_END = "[HA>]"
CLASS_START = "[HC>]"
TITLE_START = "[HT>]"
ADDRESS_START = "[HE>]"
CONFIG = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
# qs finds an instance by the path it was started with, and toggle.sh
# starts the overview by its real path (readlink -f), not through the
# ~/.config link
OVERVIEW = (CONFIG / "quickshell/menus/overview.qml").resolve()
RUNTIME = Path(os.environ.get("XDG_RUNTIME_DIR") or "/tmp")
# The picker stays open for as long as someone may take to decide
ANSWER_TIMEOUT = 600.0  # s
ANSWER_POLL = 0.1  # s
PENDING_CHECK = 1.0  # s


@dataclass
class Window:
    handle: str
    app: str
    title: str
    # Hyprland's address of the window in hex, as Quickshell has it, "" if unknown
    address: str


@dataclass
class Output:
    name: str
    x: int
    y: int
    width: int
    height: int


@dataclass
class Answer:
    choice: str  # "screen:DP-1", "window:123456" or "" for cancelled
    allow_token: bool


def parse_windows(listing: str) -> list[Window]:
    windows: list[Window] = []
    for entry in listing.split(WINDOW_END):
        if entry == "":
            continue
        window = parse_window(entry)
        if window is not None:
            windows.append(window)
    return windows


def parse_window(entry: str) -> Window | None:
    handle, separator, rest = entry.partition(CLASS_START)
    app, _, rest = rest.partition(TITLE_START)
    title, _, address = rest.partition(ADDRESS_START)
    if separator == "" or not handle.isdigit():
        return None
    return Window(handle=handle, app=app, title=title, address=hex_address(address))


def hex_address(decimal: str) -> str:
    """XDPH passes the address in decimal, 0 when it has none"""
    if not decimal.isdigit() or int(decimal) == 0:
        return ""
    return format(int(decimal), "x")


def parse_outputs(listing: str) -> list[Output]:
    """Monitors from "5:DP-1:0:0:2560:1440;…"; the name is length-prefixed, as it may
    contain a colon"""
    outputs: list[Output] = []
    rest = listing
    while rest != "":
        length_text, separator, rest = rest.partition(":")
        if separator == "" or not length_text.isdigit():
            break
        length = int(length_text)
        name = rest[:length]
        fields, _, rest = rest[length + 1 :].partition(";")
        numbers = fields.split(":")
        if len(numbers) != 4 or not all(number.lstrip("-").isdigit() for number in numbers):
            break
        x, y, width, height = (int(number) for number in numbers)
        outputs.append(Output(name=name, x=x, y=y, width=width, height=height))
    return outputs


def selection_line(answer: Answer) -> str:
    """What XDPH reads; "" for a cancelled request"""
    if answer.choice == "":
        return ""
    flags = "r" if answer.allow_token else ""
    return f"[SELECTION]{flags}/{answer.choice}"


def read_answer(path: Path) -> Answer | None:
    """The overview's answer, None while it isn't (completely) written"""
    try:
        data = json.loads(path.read_text())
    except FileNotFoundError:
        return None
    except json.JSONDecodeError:
        # Caught halfway through being written: the next poll reads it whole
        return None
    return Answer(choice=str(data.get("choice", "")), allow_token=bool(data.get("allowToken", False)))


def is_pending(returncode: int, output: str) -> bool:
    """Whether `qs ipc call sharepicker pending` says the picker still
    waits for a choice; a failed call means the overview is gone"""
    return returncode == 0 and output.strip() == "true"


def overview_pending(answer_path: Path) -> bool:
    result = subprocess.run(
        ["qs", "ipc", "-p", str(OVERVIEW), "call", "sharepicker", "pending", str(answer_path)],
        check=False,
        capture_output=True,
        text=True,
    )
    return is_pending(result.returncode, result.stdout)


def wait_for_answer(path: Path) -> Answer:
    cancelled = Answer(choice="", allow_token=False)
    deadline = time.monotonic() + ANSWER_TIMEOUT
    next_check = time.monotonic() + PENDING_CHECK
    while time.monotonic() < deadline:
        answer = read_answer(path)
        if answer is not None:
            return answer
        if time.monotonic() >= next_check:
            if not overview_pending(path):
                # The answer may have been written right before the
                # picker closed
                return read_answer(path) or cancelled
            next_check = time.monotonic() + PENDING_CHECK
        time.sleep(ANSWER_POLL)
    return cancelled


def open_picker(answer_path: Path, allow_token: bool) -> bool:
    """Whether the overview took the request"""
    request = {
        "windows": [asdict(window) for window in parse_windows(os.environ.get(WINDOW_LIST, ""))],
        "outputs": [asdict(output) for output in parse_outputs(os.environ.get(OUTPUT_LIST, ""))],
        "allowToken": allow_token,
        "answer": str(answer_path),
    }
    result = subprocess.run(
        ["qs", "ipc", "-p", str(OVERVIEW), "call", "sharepicker", "open", json.dumps(request)],
        check=False,
        capture_output=True,
    )
    return result.returncode == 0


def ask_overview(allow_token: bool) -> str | None:
    """The selection line from the overview's picker, None if it isn't
    running"""
    answer_path = RUNTIME / f"share-picker-{os.getpid()}.json"
    try:
        if not open_picker(answer_path, allow_token):
            return None
        return selection_line(wait_for_answer(answer_path))
    finally:
        answer_path.unlink(missing_ok=True)


def main() -> None:
    arguments = sys.argv[1:]
    if any(argument != ALLOW_TOKEN for argument in arguments):
        print(__doc__, file=sys.stderr)
        sys.exit(2)
    line = ask_overview(ALLOW_TOKEN in arguments)
    if line is None:
        os.execvp(FALLBACK_PICKER, [FALLBACK_PICKER, *arguments])
    if line != "":
        print(line)


if __name__ == "__main__":
    main()
