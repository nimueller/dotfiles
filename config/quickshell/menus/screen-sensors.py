#!/usr/bin/env python3
# pyright: strict
"""Turns the built-in screen with the device and follows the light around it,
with the sensors of iio-sensor-proxy (net.hadess.SensorProxy). Run by
ScreenSensors.qml for the session.

  screen-sensors.py

Rotation: only in tablet mode (modes.lua's $XDG_RUNTIME_DIR/dotfiles-tablet);
with the keyboard attached the screen goes back to the way it was set up.

Brightness: a curve over the light level, moved by what the user prefers.
Setting the brightness by hand while this runs is that preference: the
difference to the curve is kept from then on. It starts with the brightness
the screen has, so nothing jumps at login.

The system menu's switches write the settings, which are followed at once:

  ~/.local/state/quickshell-screen-sensors.json
  {"rotate": true, "brightness": true}

and this prints which sensors there are, so the menu only offers those, again
when that changes:

  {"rotate": true, "brightness": true}
"""

import json
import math
import os
import re
import subprocess
import sys
from pathlib import Path
from typing import Any, cast

import gi

gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib  # noqa: E402

RUNTIME = Path(os.environ.get("XDG_RUNTIME_DIR") or "/tmp")
TABLET = RUNTIME / "dotfiles-tablet"
SETTINGS = Path.home() / ".local/state/quickshell-screen-sensors.json"
BACKLIGHT = Path(__file__).resolve().parent / "backlight.py"

PROXY = "net.hadess.SensorProxy"
PROXY_PATH = "/net/hadess/SensorProxy"
BUILT_IN = re.compile(r"^(eDP|LVDS|DSI)-")
# The orientation is the edge that's up; Hyprland's transform turns the picture
TRANSFORMS = {"normal": 0, "left-up": 1, "bottom-up": 2, "right-up": 3}
# Turned while being picked up or passed on: only a lasting orientation counts
ROTATE_AFTER = 600  # ms

# Percent of the screen (backlight.py's perceived scale) at a light level
CURVE = [(0, 25), (10, 35), (50, 45), (200, 60), (1000, 80), (5000, 100)]  # lux, percent
MIN_PERCENT = 5
# Smaller differences stay: the light flickers, the screen mustn't
THRESHOLD = 6  # percent
STEP = 1  # percent per STEP_TIME
STEP_TIME = 40  # ms
# A shadow or a passing light doesn't count
SETTLE = 1500  # ms


def curve(lux: float) -> float:
    """Percent at a light level, between CURVE's points on a logarithmic scale"""
    lux = max(lux, 0)
    for (low, low_percent), (high, high_percent) in zip(CURVE, CURVE[1:], strict=False):
        if lux <= high:
            share = (math.log1p(lux) - math.log1p(low)) / (math.log1p(high) - math.log1p(low))
            return low_percent + share * (high_percent - low_percent)
    return CURVE[-1][1]


def target(lux: float, preference: float) -> int:
    return round(min(max(curve(lux) + preference, MIN_PERCENT), 100))


def settings(text: str) -> dict[str, bool]:
    """Both are on unless switched off"""
    try:
        given: object = json.loads(text)
    except ValueError:
        given = None
    values = cast(dict[str, object], given) if isinstance(given, dict) else {}
    return {key: values.get(key) is not False for key in ("rotate", "brightness")}


def read(path: Path) -> str:
    try:
        return path.read_text()
    except OSError:
        return ""


def built_in(monitors: list[dict[str, Any]]) -> dict[str, Any] | None:
    return next((m for m in monitors if BUILT_IN.match(str(m.get("name", "")))), None)


def monitor_lua(monitor: dict[str, Any], transform: int) -> str:
    """hl.monitor() as the monitor is now, with another transform"""
    fields = [
        f'output = "{monitor["name"]}"',
        f'mode = "{monitor["width"]}x{monitor["height"]}@{monitor["refreshRate"]:.2f}"',
        f'position = "{monitor["x"]}x{monitor["y"]}"',
        f"scale = {monitor['scale']}",
        f"transform = {transform}",
    ]
    if monitor.get("vrr"):
        fields.append("vrr = 1")
    if "2101010" in str(monitor.get("currentFormat", "")):
        fields.append("bitdepth = 10")
    return f"hl.monitor({{ {', '.join(fields)} }})"


def hyprctl_monitors() -> list[dict[str, Any]]:
    result = subprocess.run(["hyprctl", "monitors", "-j"], capture_output=True, text=True, check=False)
    try:
        return json.loads(result.stdout)
    except ValueError:
        return []


def backlight(*args: str) -> int | None:
    """backlight.py's percent afterwards, None without a backlight"""
    result = subprocess.run([sys.executable, str(BACKLIGHT), *args], capture_output=True, text=True, check=False)
    return int(result.stdout) if result.returncode == 0 and result.stdout.strip().isdigit() else None


class Rotation:
    def __init__(self) -> None:
        monitor = built_in(hyprctl_monitors())
        # How the screen is set up, for the way back
        self.home = int(monitor["transform"]) if monitor else 0
        self.orientation = "normal"
        self.timer = 0

    def update(self, orientation: str) -> None:
        self.orientation = orientation
        if self.timer:
            GLib.source_remove(self.timer)
        self.timer = GLib.timeout_add(ROTATE_AFTER, self.apply)

    def apply(self) -> bool:
        self.timer = 0
        turns = settings(read(SETTINGS))["rotate"] and read(TABLET).strip() == "true"
        # Lying flat ("undefined") says nothing: the screen stays as it is
        if turns and self.orientation not in TRANSFORMS:
            return False
        wanted = (self.home + TRANSFORMS[self.orientation]) % 4 if turns else self.home
        monitor = built_in(hyprctl_monitors())
        if monitor and monitor["transform"] != wanted:
            subprocess.run(["hyprctl", "eval", monitor_lua(monitor, wanted)], capture_output=True, check=False)
        return False


class Brightness:
    def __init__(self) -> None:
        self.lux: float | None = None
        self.preference: float | None = None
        self.last: int | None = None  # what this set, to notice other changes
        self.goal = 0
        self.settle = 0
        self.fade = 0

    def update(self, lux: float) -> None:
        self.lux = lux
        if not self.settle and not self.fade:
            self.settle = GLib.timeout_add(SETTLE, self.apply)

    def apply(self) -> bool:
        self.settle = 0
        now = backlight("get")
        if now is None or self.lux is None:
            return False
        if not settings(read(SETTINGS))["brightness"]:
            self.preference = None  # starts again from the brightness then
            return False
        if self.preference is None or now != self.last:
            self.preference = now - curve(self.lux)
            self.last = now
            return False
        self.goal = target(self.lux, self.preference)
        if abs(self.goal - now) >= THRESHOLD:
            self.fade = GLib.timeout_add(STEP_TIME, self.step)
        return False

    def step(self) -> bool:
        now = backlight("get")
        # Set by hand meanwhile: apply() takes it as the new preference
        if now is None or now != self.last or now == self.goal:
            self.fade = 0
            return False
        next_percent = now + max(-STEP, min(STEP, self.goal - now))
        self.last = backlight("set", str(next_percent))
        if self.last == now:  # finer than the backlight's steps
            self.fade = 0
            return False
        return True


class Sensors:
    def __init__(self) -> None:
        self.rotation = Rotation()
        self.brightness = Brightness()
        self.bus = Gio.bus_get_sync(Gio.BusType.SYSTEM)
        self.bus.signal_subscribe(
            PROXY,
            "org.freedesktop.DBus.Properties",
            "PropertiesChanged",
            PROXY_PATH,
            None,
            Gio.DBusSignalFlags.NONE,
            self.on_changed,
        )
        Gio.bus_watch_name_on_connection(
            self.bus, PROXY, Gio.BusNameWatcherFlags.NONE, self.on_appeared, self.on_vanished
        )
        # Turning the keyboard away or a switch in the menu isn't a sensor's change
        self.watches = [self.watch(TABLET), self.watch(SETTINGS)]

    def watch(self, path: Path) -> Gio.FileMonitor:
        monitor = Gio.File.new_for_path(str(path)).monitor_file(Gio.FileMonitorFlags.NONE, None)
        monitor.connect("changed", self.on_file)
        return monitor

    def on_file(self, *_args: object) -> None:
        self.rotation.update(self.rotation.orientation)
        if self.brightness.lux is not None:
            self.brightness.update(self.brightness.lux)

    def on_appeared(self, *_args: object) -> None:
        self.find_sensors()

    def find_sensors(self) -> None:
        found = {"rotate": bool(self.get("HasAccelerometer")), "brightness": bool(self.get("HasAmbientLight"))}
        if found["brightness"] and backlight("get") is None:
            found["brightness"] = False
        print(json.dumps(found), flush=True)
        if found["rotate"]:
            self.call("ClaimAccelerometer")
            self.rotation.update(str(self.get("AccelerometerOrientation")))
        if found["brightness"]:
            self.call("ClaimLight")
            self.light(self.get("LightLevel"))

    def on_vanished(self, *_args: object) -> None:
        print(json.dumps({"rotate": False, "brightness": False}), flush=True)

    def on_changed(self, *args: Any) -> None:
        _interface, changed, _invalidated = args[5].unpack()
        # A sensor can show up well after the proxy, during boot
        if "HasAccelerometer" in changed or "HasAmbientLight" in changed:
            self.find_sensors()
        if "AccelerometerOrientation" in changed:
            self.rotation.update(str(changed["AccelerometerOrientation"]))
        if "LightLevel" in changed:
            self.light(changed["LightLevel"])

    def light(self, level: object) -> None:
        if isinstance(level, int | float) and level >= 0:
            self.brightness.update(float(level))

    def call(self, method: str) -> None:
        self.request(PROXY, method, None)

    def get(self, name: str) -> object:
        answer = self.request("org.freedesktop.DBus.Properties", "Get", GLib.Variant("(ss)", (PROXY, name)))
        return answer[0] if answer else None

    def request(self, interface: str, method: str, arguments: GLib.Variant | None) -> Any:
        try:
            answer = self.bus.call_sync(
                PROXY, PROXY_PATH, interface, method, arguments, None, Gio.DBusCallFlags.NONE, 5000, None
            )
        except GLib.Error as error:
            print(f"{method}: {error.message}", file=sys.stderr)
            return None
        return answer.unpack()


def main(args: list[str]) -> int:
    if args:
        print(__doc__, file=sys.stderr)
        return 2
    sensors = Sensors()
    try:
        GLib.MainLoop().run()  # pyright: ignore[reportUnknownMemberType]
    except KeyboardInterrupt:
        pass
    del sensors
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
