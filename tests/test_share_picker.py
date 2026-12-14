# pyright: strict
import tempfile
import unittest
from pathlib import Path

from helpers import load

share_picker = load("pkgs/scripts/share-picker.py")


class ParseWindows(unittest.TestCase):
    def test_two_windows(self) -> None:
        listing = "12[HC>]kitty[HT>]~/dotfiles[HE>]94812345678[HA>]7[HC>]brave-browser[HT>]News[HE>]0[HA>]"
        windows = share_picker.parse_windows(listing)
        self.assertEqual(
            windows,
            [
                share_picker.Window(handle="12", app="kitty", title="~/dotfiles", address="161341954e"),
                share_picker.Window(handle="7", app="brave-browser", title="News", address=""),
            ],
        )

    def test_empty(self) -> None:
        self.assertEqual(share_picker.parse_windows(""), [])

    def test_broken_entry_is_skipped(self) -> None:
        windows = share_picker.parse_windows("nonsense[HA>]3[HC>]a[HT>]b[HE>]16[HA>]")
        self.assertEqual(windows, [share_picker.Window(handle="3", app="a", title="b", address="10")])


class ParseOutputs(unittest.TestCase):
    def test_two_monitors(self) -> None:
        outputs = share_picker.parse_outputs("4:DP-1:0:0:2560:1440;8:HDMI-A-1:2560:-200:1920:1080;")
        self.assertEqual(
            outputs,
            [
                share_picker.Output(name="DP-1", x=0, y=0, width=2560, height=1440),
                share_picker.Output(name="HDMI-A-1", x=2560, y=-200, width=1920, height=1080),
            ],
        )

    def test_name_with_colon(self) -> None:
        outputs = share_picker.parse_outputs("5:a:b:c:1:2:3:4;")
        self.assertEqual(outputs, [share_picker.Output(name="a:b:c", x=1, y=2, width=3, height=4)])

    def test_broken_rest_is_dropped(self) -> None:
        outputs = share_picker.parse_outputs("4:DP-1:0:0:2560:1440;x:y")
        self.assertEqual([output.name for output in outputs], ["DP-1"])


class SelectionLine(unittest.TestCase):
    def test_screen_with_token(self) -> None:
        answer = share_picker.Answer(choice="screen:DP-1", allow_token=True)
        self.assertEqual(share_picker.selection_line(answer), "[SELECTION]r/screen:DP-1")

    def test_window_without_token(self) -> None:
        answer = share_picker.Answer(choice="window:12", allow_token=False)
        self.assertEqual(share_picker.selection_line(answer), "[SELECTION]/window:12")

    def test_cancelled(self) -> None:
        answer = share_picker.Answer(choice="", allow_token=True)
        self.assertEqual(share_picker.selection_line(answer), "")


class ReadAnswer(unittest.TestCase):
    def test_missing_half_and_whole(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "answer.json"
            self.assertIsNone(share_picker.read_answer(path))
            path.write_text('{"choice": "scr')
            self.assertIsNone(share_picker.read_answer(path))
            path.write_text('{"choice": "screen:DP-1", "allowToken": true}')
            self.assertEqual(
                share_picker.read_answer(path),
                share_picker.Answer(choice="screen:DP-1", allow_token=True),
            )


class IsPending(unittest.TestCase):
    def test_open_picker(self) -> None:
        self.assertTrue(share_picker.is_pending(0, "true\n"))

    def test_closed_picker(self) -> None:
        self.assertFalse(share_picker.is_pending(0, "false\n"))

    def test_overview_gone(self) -> None:
        self.assertFalse(share_picker.is_pending(1, ""))


if __name__ == "__main__":
    unittest.main()
