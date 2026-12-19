#!/usr/bin/env python3
# pyright: strict
"""What can go from the disk, for the cleanup menu (Cleanup.qml).

  cleanup.py scan
  cleanup.py clean <id> [<name> …]

scan prints one JSON object, biggest first, without what's next to nothing or
what this machine doesn't have:

  {"free": 24700000000, "items": [{"id": "nix", "title": "Old Nix generations",
   "detail": "…", "bytes": 11500000000, "blocked": ""}]}

blocked says why it can't go right now (a running program), for the menu.
Orphaned packages also carry "contents": [["name", bytes], …], for the menu to
list them before anything goes; clean then only removes the names it's given.
clean prints {"ok": true} or {"error": "…"}.

There is no searching for "junk": this is a fixed list of places that are
either the trash or come back by themselves, and each goes through the tool
that owns it. A cache of a running program stays. These limits matter:
- orphaned packages: what was only installed for another package that's gone
  (mostly what AUR packages needed to build), never what the package lists
  in system/packages name.
- pacman: paccache keeps the last version of everything, and all cached
  versions of what ships kernel modules: an older kernel package can be the
  way back into a machine whose new kernel doesn't boot.
- nix: the current generations stay, older ones can't be rolled back to.
- AUR builds: what yay -Sc --aur removes. The folders of packages that are
  gone, and in those of installed ones what git doesn't track (old sources
  and built packages); the AUR checkout stays for yay's diffs.
"""

import functools
import json
import os
import re
import shutil
import subprocess
import sys
from collections.abc import Callable, Iterable
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path

from i18n import tr

HOME = Path.home()
TRASH = HOME / ".local/share/Trash"
FLATPAK_REMOVED = HOME / ".local/share/flatpak/.removed"
FLATPAK_APPS = HOME / ".var/app"
GRADLE = [HOME / ".gradle" / name for name in ("caches", "jdks", "wrapper")]
NIX_PROFILES = HOME / ".local/state/nix/profiles"
CACHE = Path(os.environ.get("XDG_CACHE_HOME") or HOME / ".cache")
AUR_BUILDS = CACHE / "yay"
CRASH_REPORTS = CACHE / "quickshell/crashes"
INSTALLED_PACKAGES = Path("/var/lib/pacman/local")
# setup.sh's lists of the wanted packages; menus/ is linked from the repository
PACKAGE_LISTS = Path(__file__).resolve().parents[3] / "system/packages"
JOURNAL_KEEP = 100 * 1024**2
WORTH_SHOWING = 1024**2
UNITS = {"": 1, "B": 1, "K": 1024, "M": 1024**2, "G": 1024**3, "T": 1024**4}


def run(*command: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(command, capture_output=True, text=True, check=False)


def lines(output: str) -> list[str]:
    return [line.strip() for line in output.splitlines() if line.strip()]


def parse_size(text: str) -> int:
    """Bytes of "521.4M" or "794.79 MiB", 0 without a size"""
    match = re.match(r"([\d.]+)\s*([KMGT]?)", text)
    return int(float(match[1]) * UNITS[match[2]]) if match else 0


def disk_usage(paths: Iterable[Path]) -> int:
    existing = [str(path) for path in paths if path.exists()]
    if not existing:
        return 0
    total = run("du", "-scB1", "--", *existing).stdout.splitlines()
    return int(total[-1].split()[0]) if total else 0


def remove_contents(folder: Path) -> None:
    for entry in folder.iterdir():
        if entry.is_dir() and not entry.is_symlink():
            shutil.rmtree(entry, ignore_errors=True)
        else:
            entry.unlink(missing_ok=True)


def allow_removal(folder: Path) -> None:
    """makepkg leaves pkg/ folders as d--x--x--x: they can't be listed, so
    neither du nor a removal gets into them until they're readable again"""
    run("chmod", "-R", "u+rwX", "--", str(folder))


def privileged(*command: str) -> str:
    """Through polkit's password prompt: the error, "" if it worked"""
    result = run("pkexec", *command)
    if result.returncode in (126, 127):
        return tr("Cancelled")
    return result.stderr.strip() if result.returncode else ""


def running_flatpaks() -> set[str]:
    if not shutil.which("flatpak"):
        return set()
    return set(lines(run("flatpak", "ps", "--columns=application").stdout))


# Trash -----------------------------------------------------------------------


def scan_trash() -> tuple[int, str, str]:
    return disk_usage([TRASH]), tr("Deleted for good"), ""


def clean_trash() -> str:
    result = run("gio", "trash", "--empty")
    return result.stderr.strip() if result.returncode else ""


# Flatpak ---------------------------------------------------------------------


def removed_app(folder: str) -> str:
    """.removed/com.brave.Browser-1ec59ab… → com.brave.Browser"""
    return folder.rsplit("-", 1)[0]


def split_running[T](folders: Iterable[T], app: Callable[[T], str]) -> tuple[list[T], list[str]]:
    """Those whose app isn't running, and the names of those that are"""
    running = running_flatpaks()
    free: list[T] = []
    busy: list[str] = []
    for folder in folders:
        if app(folder) in running:
            busy.append(app(folder))
        else:
            free.append(folder)
    return free, sorted(set(busy))


def app_caches() -> list[Path]:
    return sorted(FLATPAK_APPS.glob("*/cache"))


def scan_app_caches() -> tuple[int, str, str]:
    free, busy = split_running(app_caches(), lambda cache: cache.parent.name)
    detail = tr("Apps fill them again as needed")
    blocked = tr("Close %1", ", ".join(busy)) if busy and not free else ""
    if busy and free:
        detail = tr("Skips %1: running", ", ".join(busy))
    size = disk_usage(free) or disk_usage(app_caches())
    return size, detail, blocked


def clean_app_caches() -> str:
    for cache in split_running(app_caches(), lambda cache: cache.parent.name)[0]:
        remove_contents(cache)
    return ""


def removed_flatpaks() -> list[Path]:
    return sorted(FLATPAK_REMOVED.glob("*"))


def scan_flatpak() -> tuple[int, str, str]:
    free, busy = split_running(removed_flatpaks(), lambda path: removed_app(path.name))
    blocked = tr("Close %1", ", ".join(busy)) if busy and not free else ""
    size = disk_usage(free) or disk_usage(removed_flatpaks())
    return size, tr("Old versions, and runtimes nothing uses"), blocked


def clean_flatpak() -> str:
    # Flatpak keeps a replaced version here only while it still runs
    for folder in split_running(removed_flatpaks(), lambda path: removed_app(path.name))[0]:
        shutil.rmtree(folder, ignore_errors=True)
    run("flatpak", "uninstall", "--unused", "--noninteractive", "-y")
    return ""


# Gradle ----------------------------------------------------------------------


def scan_gradle() -> tuple[int, str, str]:
    blocked = tr("A build is running") if run("pgrep", "-f", "GradleDaemon").returncode == 0 else ""
    return disk_usage(GRADLE), tr("Downloaded again by the next build"), blocked


def clean_gradle() -> str:
    for folder in GRADLE:
        shutil.rmtree(folder, ignore_errors=True)
    return ""


# Quickshell crash reports ----------------------------------------------------


def crash_reports() -> list[Path]:
    return sorted(path for path in CRASH_REPORTS.glob("*") if path.is_dir())


def scan_crash_reports() -> tuple[int, str, str]:
    reports = crash_reports()
    return disk_usage(reports), tr("%1 reports of past crashes, each with a copy of the program", len(reports)), ""


def clean_crash_reports() -> str:
    for report in crash_reports():
        shutil.rmtree(report, ignore_errors=True)
    return ""


# AUR builds ------------------------------------------------------------------


def parse_package_desc(text: str) -> set[str]:
    """The name and the base (the AUR package it was built from) in a
    package's entry in pacman's database (local/<name>-<version>/desc)"""
    names: set[str] = set()
    field = ""
    for line in text.splitlines():
        if line.startswith("%") and line.endswith("%"):
            field = line
        elif line and field in ("%NAME%", "%BASE%"):
            names.add(line)
    return names


def installed_bases() -> set[str]:
    """Names and bases of everything installed: yay names a build folder
    after the base, which can differ from the package's name"""
    names: set[str] = set()
    for desc in INSTALLED_PACKAGES.glob("*/desc"):
        names |= parse_package_desc(desc.read_text(errors="replace"))
    return names


def split_builds(folders: Iterable[Path], installed: set[str]) -> tuple[list[Path], list[Path]]:
    """Build folders of packages that are gone, and of installed ones"""
    gone: list[Path] = []
    kept: list[Path] = []
    for folder in folders:
        if folder.name in installed:
            kept.append(folder)
        else:
            gone.append(folder)
    return gone, kept


def aur_builds() -> tuple[list[Path], list[Path]]:
    folders = sorted(path for path in AUR_BUILDS.glob("*") if path.is_dir())
    return split_builds(folders, installed_bases())


def untracked(folder: Path) -> list[Path]:
    """What git clean would remove from an AUR checkout"""
    output = run("git", "-C", str(folder), "clean", "-ndx").stdout
    prefix = "Would remove "
    return [folder / line[len(prefix) :] for line in lines(output) if line.startswith(prefix)]


def building() -> bool:
    return any(run("pgrep", "-x", name).returncode == 0 for name in ("yay", "makepkg"))


def scan_aur() -> tuple[int, str, str]:
    gone, kept = aur_builds()
    # Leaves out what's in unreadable pkg/ folders: a scan changes nothing
    size = disk_usage(gone) + disk_usage(path for folder in kept for path in untracked(folder))
    blocked = tr("A build is running") if building() else ""
    return size, tr("Old sources and built packages, and %1 packages that are gone", len(gone)), blocked


def clean_aur() -> str:
    if building():
        return tr("A build is running")
    gone, kept = aur_builds()
    for folder in gone:
        allow_removal(folder)
        shutil.rmtree(folder, ignore_errors=True)
    for folder in kept:
        allow_removal(folder)
        run("git", "-C", str(folder), "clean", "-ffdx")
    return ""


# pacman ----------------------------------------------------------------------


def paccache_args() -> list[str]:
    kernels = lines(run("pacman", "-Qqo", "/usr/lib/modules").stdout)
    return ["-k1", *(["-i", ",".join(kernels)] if kernels else [])]


def parse_paccache(output: str) -> int:
    match = re.search(r"disk space saved: ([^)]+)\)", output)
    return parse_size(match[1]) if match else 0


def scan_pacman() -> tuple[int, str, str]:
    output = run("paccache", "-d", *paccache_args()).stdout
    return parse_paccache(output), tr("Keeps the newest of each, and every kernel"), ""


def clean_pacman() -> str:
    return privileged("/usr/bin/paccache", "-r", *paccache_args())


# Orphaned packages -----------------------------------------------------------


def listed_packages(lists: Iterable[str]) -> set[str]:
    """The names in the package lists, read like setup.sh does"""
    return {line for text in lists for line in lines(text) if not line.startswith("#")}


def parse_removal(output: str) -> dict[str, int]:
    """pacman -Rsp --print-format "%n %s": each name with its installed bytes"""
    sizes: dict[str, int] = {}
    for line in lines(output):
        name, _, size = line.partition(" ")
        sizes[name] = int(size) if size.isdigit() else 0
    return sizes


# Once per run: scan asks for the size and for the list
@functools.cache
def orphans() -> dict[str, int]:
    """What pacman -Rns would remove with the orphans, minus every listed package.

    A listed package can be installed as a dependency, and then counts as an
    orphan. The rest is removed without -s: if a kept package still needs one
    of them, pacman refuses the whole removal instead of breaking it.
    """
    texts = [path.read_text() for path in sorted(PACKAGE_LISTS.glob("*.txt"))]
    if not texts:
        # Without the lists nothing says what's wanted
        return {}
    listed = listed_packages(texts)
    unlisted = [name for name in lines(run("pacman", "-Qdtq").stdout) if name not in listed]
    if not unlisted:
        return {}
    removal = parse_removal(run("pacman", "-Rsp", "--print-format", "%n %s", "--", *unlisted).stdout)
    return {name: size for name, size in removal.items() if name not in listed}


def scan_orphans() -> tuple[int, str, str]:
    found = orphans()
    return sum(found.values()), tr("%1 packages nothing depends on any more", len(found)), ""


def clean_orphans(confirmed: list[str]) -> str:
    """Only what the menu listed and is still an orphan now"""
    found = orphans()
    names = sorted(name for name in set(confirmed) if name in found)
    if not names:
        return ""
    return privileged("/usr/bin/pacman", "-Rn", "--noconfirm", "--", *names)


# Journal ---------------------------------------------------------------------


def parse_journal(output: str) -> int:
    match = re.search(r"take up ([\d.]+\s*[KMGT]?)", output)
    return parse_size(match[1]) if match else 0


def scan_journal() -> tuple[int, str, str]:
    used = parse_journal(run("journalctl", "--disk-usage").stdout)
    return max(0, used - JOURNAL_KEEP), tr("Keeps the newest %1 MB", JOURNAL_KEEP // 1024**2), ""


def clean_journal() -> str:
    return privileged("/usr/bin/journalctl", f"--vacuum-size={JOURNAL_KEEP // 1024**2}M")


# Nix -------------------------------------------------------------------------


def old_generations(links: Iterable[str], current: Iterable[str]) -> list[str]:
    """Numbered links of a profile (profile-9-link) that aren't current ones"""
    keep = set(current)
    return sorted(link for link in links if re.search(r"-\d+-link$", link) and link not in keep)


def nix_sizes(paths: list[str]) -> int:
    total = 0
    for start in range(0, len(paths), 500):
        output = run("nix-store", "--query", "--size", *paths[start : start + 500]).stdout
        total += sum(int(line) for line in lines(output))
    return total


def scan_nix() -> tuple[int, str, str]:
    profiles = [path.name for path in NIX_PROFILES.iterdir()] if NIX_PROFILES.exists() else []
    current_links = [p for p in profiles if not p.endswith("-link")]
    current = [str(NIX_PROFILES / p) for p in current_links]
    old = [
        str(NIX_PROFILES / link)
        for link in old_generations(profiles, [(NIX_PROFILES / p).readlink().name for p in current_links])
    ]
    dead = set(lines(run("nix-store", "--gc", "--print-dead").stdout))
    keep = set(lines(run("nix-store", "--query", "--requisites", *current).stdout)) if current else set[str]()
    stale = set(lines(run("nix-store", "--query", "--requisites", *old).stdout)) if old else set[str]()
    detail = tr("%1 old versions, the current one stays", len(old)) if old else tr("Nothing uses it any more")
    return nix_sizes(sorted((dead | stale) - keep)), detail, ""


def clean_nix() -> str:
    result = run("nix-collect-garbage", "-d")
    return result.stderr.strip()[-200:] if result.returncode else ""


# -----------------------------------------------------------------------------


@dataclass(frozen=True)
class Place:
    title: str
    tool: str
    scan: Callable[[], tuple[int, str, str]]  # bytes, detail, blocked
    clean: Callable[[list[str]], str]  # given the confirmed names; the error, "" if it worked
    # What the menu lists to be confirmed (name → bytes); clean then only
    # removes the confirmed names
    contents: Callable[[], dict[str, int]] | None = None


def ignoring_names(clean: Callable[[], str]) -> Callable[[list[str]], str]:
    """A clean for a place the menu doesn't list the contents of"""
    return lambda _confirmed: clean()


PLACES = {
    "trash": Place(tr("Trash"), "gio", scan_trash, ignoring_names(clean_trash)),
    "nix": Place(tr("Unused Nix packages"), "nix-collect-garbage", scan_nix, ignoring_names(clean_nix)),
    "pacman": Place(tr("Package cache"), "paccache", scan_pacman, ignoring_names(clean_pacman)),
    "aur": Place(tr("AUR builds"), "yay", scan_aur, ignoring_names(clean_aur)),
    "orphans": Place(tr("Orphaned packages"), "pacman", scan_orphans, clean_orphans, orphans),
    "app-cache": Place(tr("App caches"), "du", scan_app_caches, ignoring_names(clean_app_caches)),
    "flatpak": Place(tr("Flatpak leftovers"), "flatpak", scan_flatpak, ignoring_names(clean_flatpak)),
    "gradle": Place(tr("Gradle caches"), "du", scan_gradle, ignoring_names(clean_gradle)),
    "crashes": Place(tr("Quickshell crash reports"), "du", scan_crash_reports, ignoring_names(clean_crash_reports)),
    "journal": Place(tr("System logs"), "journalctl", scan_journal, ignoring_names(clean_journal)),
}


def scan_place(item: tuple[str, Place]) -> dict[str, object] | None:
    key, place = item
    if not shutil.which(place.tool):
        return None
    try:
        size, detail, blocked = place.scan()
    except (OSError, ValueError):
        return None
    if size < WORTH_SHOWING:
        return None
    entry: dict[str, object] = {"id": key, "title": place.title, "detail": detail, "bytes": size, "blocked": blocked}
    if place.contents:
        entry["contents"] = sorted(place.contents().items())
    return entry


def entry_bytes(entry: dict[str, object]) -> int:
    size = entry["bytes"]
    return size if isinstance(size, int) else 0


def scan() -> dict[str, object]:
    with ThreadPoolExecutor() as pool:
        found = [item for item in pool.map(scan_place, PLACES.items()) if item]
    found.sort(key=entry_bytes, reverse=True)
    return {"free": shutil.disk_usage(HOME).free, "items": found}


def clean(key: str, confirmed: list[str]) -> dict[str, object]:
    try:
        error = PLACES[key].clean(confirmed)
    except OSError as e:
        error = str(e)
    return {"error": error} if error else {"ok": True}


def main() -> None:
    args = sys.argv[1:]
    if args == ["scan"]:
        print(json.dumps(scan()))
    elif len(args) >= 2 and args[0] == "clean" and args[1] in PLACES:
        print(json.dumps(clean(args[1], args[2:])))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
