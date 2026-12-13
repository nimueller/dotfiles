# pyright: strict
import unittest
from unittest import mock

from helpers import load

cleanup = load("config/quickshell/menus/cleanup.py")


class Sizes(unittest.TestCase):
    def test_paccache_summary(self) -> None:
        output = "==> finished dry run: 89 candidates (disk space saved: 794.79 MiB)\n"
        self.assertEqual(cleanup.parse_paccache(output), int(794.79 * 1024**2))

    def test_paccache_with_nothing_to_do(self) -> None:
        self.assertEqual(cleanup.parse_paccache("==> no candidate packages found for pruning\n"), 0)

    def test_journal_usage(self) -> None:
        output = "Archived and active journals take up 521.4M in the file system.\n"
        self.assertEqual(cleanup.parse_journal(output), int(521.4 * 1024**2))

    def test_plain_bytes(self) -> None:
        self.assertEqual(cleanup.parse_size("512"), 512)

    def test_no_size(self) -> None:
        self.assertEqual(cleanup.parse_size("none"), 0)


class Names(unittest.TestCase):
    def test_removed_flatpak_is_its_app(self) -> None:
        self.assertEqual(cleanup.removed_app("com.brave.Browser-1ec59ab"), "com.brave.Browser")

    def test_old_generations_leave_the_current_ones(self) -> None:
        links = ["home-manager", "home-manager-14-link", "home-manager-15-link", "profile", "profile-11-link"]
        self.assertEqual(
            cleanup.old_generations(links, ["home-manager-15-link", "profile-11-link"]),
            ["home-manager-14-link"],
        )

    def test_only_generations_count_as_old(self) -> None:
        self.assertEqual(cleanup.old_generations(["profile", "channels"], []), [])


class Packages(unittest.TestCase):
    def test_lists_without_comments_and_empty_lines(self) -> None:
        lists = ["# The session\nhyprland\n\nddcutil\n", "  # AUR\nyay\n"]
        self.assertEqual(cleanup.listed_packages(lists), {"hyprland", "ddcutil", "yay"})

    def test_removal_with_sizes(self) -> None:
        output = "rust 524288000\ncmake 73400320\n"
        self.assertEqual(cleanup.parse_removal(output), {"rust": 524288000, "cmake": 73400320})

    def test_removal_without_a_size(self) -> None:
        self.assertEqual(cleanup.parse_removal("meson\n"), {"meson": 0})



class ConfirmedRemoval(unittest.TestCase):
    def setUp(self) -> None:
        self.removed: list[tuple[str, ...]] = []

        def orphans() -> dict[str, int]:
            return {"rust": 1, "cmake": 2}

        def privileged(*command: str) -> str:
            self.removed.append(command)
            return ""

        for name, replacement in (("orphans", orphans), ("privileged", privileged)):
            patch = mock.patch.object(cleanup, name, replacement)
            patch.start()
            self.addCleanup(patch.stop)

    def test_only_confirmed_orphans_go(self) -> None:
        cleanup.clean_orphans(["rust", "linux", "rust"])
        self.assertEqual(self.removed, [("/usr/bin/pacman", "-Rn", "--noconfirm", "--", "rust")])

    def test_nothing_confirmed_removes_nothing(self) -> None:
        cleanup.clean_orphans([])
        self.assertEqual(self.removed, [])


if __name__ == "__main__":
    unittest.main()
