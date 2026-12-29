# pyright: strict
import unittest
from typing import Any
from unittest import mock

from helpers import load

sensors = load("config/quickshell/menus/screen-sensors.py")

PANEL: dict[str, Any] = {
    "name": "eDP-1",
    "width": 2880,
    "height": 1920,
    "refreshRate": 60.0,
    "x": 0,
    "y": 0,
    "scale": 2.0,
    "transform": 0,
    "vrr": False,
    "currentFormat": "XRGB8888",
}


class Curve(unittest.TestCase):
    def test_points_and_ends(self) -> None:
        for lux, percent in sensors.CURVE:
            self.assertAlmostEqual(sensors.curve(lux), percent)
        self.assertEqual(sensors.curve(-1), sensors.CURVE[0][1])
        self.assertEqual(sensors.curve(100000), 100)

    def test_rises_with_the_light(self) -> None:
        values = [sensors.curve(lux) for lux in range(0, 6000, 7)]
        self.assertEqual(values, sorted(values))

    def test_target_keeps_the_preference_within_the_range(self) -> None:
        self.assertEqual(sensors.target(10, 15), 50)
        self.assertEqual(sensors.target(0, -90), sensors.MIN_PERCENT)
        self.assertEqual(sensors.target(5000, 30), 100)


class Settings(unittest.TestCase):
    def test_on_unless_switched_off(self) -> None:
        self.assertEqual(sensors.settings(""), {"rotate": True, "brightness": True})
        self.assertEqual(sensors.settings("[1]"), {"rotate": True, "brightness": True})
        self.assertEqual(sensors.settings('{"rotate": false}'), {"rotate": False, "brightness": True})


class Monitor(unittest.TestCase):
    def test_only_the_built_in_one(self) -> None:
        self.assertIs(sensors.built_in([{"name": "DP-1"}, PANEL]), PANEL)
        self.assertIsNone(sensors.built_in([{"name": "DP-1"}, {"name": "HDMI-A-1"}]))

    def test_keeps_everything_but_the_transform(self) -> None:
        self.assertEqual(
            sensors.monitor_lua(PANEL, 1),
            'hl.monitor({ output = "eDP-1", mode = "2880x1920@60.00", position = "0x0", scale = 2.0, transform = 1 })',
        )
        deep = {**PANEL, "vrr": True, "currentFormat": "XBGR2101010"}
        self.assertIn("vrr = 1, bitdepth = 10", sensors.monitor_lua(deep, 0))


class Rotation(unittest.TestCase):
    def turned(self, orientation: str, tablet: str, options: str = "", now: int = 0) -> str | None:
        """What Hyprland is told, None for nothing"""
        files = {sensors.TABLET: tablet, sensors.SETTINGS: options}
        monitors = mock.patch.object(sensors, "hyprctl_monitors", return_value=[{**PANEL, "transform": now}])
        with monitors, mock.patch.object(sensors, "read", side_effect=files.get):
            rotation = sensors.Rotation()
            rotation.home = 0
            rotation.orientation = orientation
            with mock.patch.object(sensors.subprocess, "run") as run:
                rotation.apply()
        return run.call_args.args[0][2] if run.called else None

    def test_turns_in_tablet_mode_only(self) -> None:
        self.assertIn("transform = 1", self.turned("left-up", "true\n") or "")
        self.assertIsNone(self.turned("left-up", "false\n"))

    def test_goes_back_with_the_keyboard_or_when_switched_off(self) -> None:
        self.assertIn("transform = 0", self.turned("left-up", "false\n", now=1) or "")
        self.assertIn("transform = 0", self.turned("left-up", "true\n", '{"rotate": false}', now=1) or "")

    def test_lying_flat_changes_nothing(self) -> None:
        self.assertIsNone(self.turned("undefined", "true\n", now=1))


class Brightness(unittest.TestCase):
    def run_at(self, brightness: Any, lux: float, percent: int) -> bool:
        """Whether it starts to fade at a light level and a brightness"""
        brightness.lux = lux
        with (
            mock.patch.object(sensors, "backlight", return_value=percent),
            mock.patch.object(sensors, "read", return_value=""),
            mock.patch.object(sensors.GLib, "timeout_add", return_value=7) as add,
        ):
            brightness.apply()
        return add.called

    def test_starts_where_the_screen_is_and_follows_the_light(self) -> None:
        brightness = sensors.Brightness()
        self.assertFalse(self.run_at(brightness, 10, 50))
        self.assertEqual(brightness.preference, 15)
        self.assertFalse(self.run_at(brightness, 12, 50))
        self.assertTrue(self.run_at(brightness, 1000, 50))
        self.assertEqual(brightness.goal, 95)

    def test_a_change_by_hand_becomes_the_preference(self) -> None:
        brightness = sensors.Brightness()
        self.run_at(brightness, 10, 50)
        self.assertFalse(self.run_at(brightness, 10, 30))
        self.assertEqual(brightness.preference, -5)


if __name__ == "__main__":
    unittest.main()
