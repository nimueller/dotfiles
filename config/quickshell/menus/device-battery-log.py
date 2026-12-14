#!/usr/bin/env python3
# pyright: strict
"""The charge history of the wireless devices' batteries and how long each
one lasts, for the battery menu (battery.qml). DeviceBatteryWatch.qml in the
daemon runs it when a device's charge changes and every few minutes.

  device-battery-log.py '[{"key": ..., "percent": ..., "state": ..., "answered": ...}, ...]'

Takes the devices as Batteries.qml lists them: `key` names the device,
`percent` is 0 to 100, `state` "charging" (also full on the cable),
"draining" or "unknown", `answered` when the device itself last answered
(seconds since the epoch), 0 where that isn't known. A device's charge or
state that differs from its last sample is appended to
~/.local/state/device-batteries/samples.csv, which keeps 180 days.

awake.csv next to it keeps from when to when each device answered, also for
180 days. A device that sleeps doesn't answer, so this tells use from rest
while the percentage stays the same. Use at another computer isn't in it.

Some devices report a percentage that follows the cell's voltage: it falls
slowly at first and races through the last third, and the charging current
lifts it by tens of percent at once. CURVES turns it into the charge that's
really there: while draining the share of the time awake that's left,
measured over one whole discharge in awake.csv, while charging the share of
the time to full, measured over one whole charge. The estimates and the
menu use that charge, while samples.csv keeps what the device reported, for
the next measurement.

Prints {"charges": {key: {"reported": ..., "state": ..., "left": ...}},
"estimates": {key: {...}}}: `charges` for each device passed in that has a
curve for its state, the percent and state passed in and the charge really
there at them, and `estimates` for each draining device whose pace is
known:
  left      seconds until empty at that pace
  pace      percent per second
  measured  "now": since this charge; "before": not enough of that yet, so
            the pace of the charge before; "use": the last use

There are two paces, and the one that leaves less time counts:
- The average is the charge used over the whole time since the device was
  last charged, nights and days off included. A charge counts as used up
  from the first sample after the cable came off to now; it needs at least
  CHARGE_MINIMUM.
- The last use shows when the device drains much faster than that, where the
  average would promise a day for what is gone within the hour. Samples at
  most USE_GAP apart belong to one use; it needs at least USE_MINIMUM, and
  counts until USE_MAX_AGE after its end or the next charge, so one long
  evening doesn't decide for days.

A rise of RISE_PERCENT or more ends a charge as well: the device was charged
where this machine didn't see it (another computer, the KVM switched away),
while smaller ones are the voltage-based readings of some devices recovering
after a load.
"""

import csv
import fcntl
import io
import itertools
import json
import os
import sys
import time
from dataclasses import dataclass
from pathlib import Path
from typing import cast

STATE = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state") / "device-batteries"
SAMPLES = STATE / "samples.csv"
AWAKE = STATE / "awake.csv"
LOCK = STATE / "lock"
# Long enough to look at a whole discharge weeks later
KEEP_DAYS = 180
DAY = 86400
HOUR = 3600
RISE_PERCENT = 5
USE_GAP = HOUR / 2
USE_MAX_AGE = DAY
# Corsair devices are asked every two minutes: one missed answer is no sleep
AWAKE_GAP = 5 * 60
STATES = {"charging": "c", "draining": "d", "unknown": "u"}
STATE_NAMES = {letter: name for name, letter in STATES.items()}
CHARGING = "c"
DRAINING = "d"
# Reported percent → percent really charged, by key and state; in between
# linear. Draining: the share of the time awake left, the mouse lasted about
# 70 hours awake from full. Charging: the share of the time on the cable to
# full, about 53 minutes from empty.
CURVES: dict[str, dict[str, list[tuple[float, float]]]] = {
    "Corsair mouse": {
        DRAINING: [
            (0, 0),
            (5, 0.4),
            (10, 0.8),
            (15, 1.3),
            (20, 1.9),
            (25, 2.7),
            (30, 3.6),
            (35, 5.2),
            (40, 14),
            (45, 26),
            (50, 42.6),
            (55, 54.2),
            (60, 61.5),
            (65, 65.7),
            (70, 70.8),
            (75, 76.4),
            (80, 82.2),
            (85, 87.2),
            (90, 90.9),
            (95, 95.5),
            (100, 100),
        ],
        CHARGING: [
            (0, 0),
            (58, 4),
            (63, 8),
            (65, 16),
            (68, 24),
            (70, 32),
            (72, 43),
            (74, 51),
            (76, 58),
            (78, 62),
            (80, 66),
            (83, 73),
            (85, 77),
            (88, 81),
            (90, 85),
            (93, 89),
            (96, 92),
            (100, 100),
        ],
    },
}


@dataclass
class Sample:
    time: float
    key: str
    percent: float
    state: str  # a letter of STATES


@dataclass
class Awake:
    """A time in which a device kept answering"""

    start: float
    end: float
    key: str


@dataclass
class Estimate:
    left: float
    pace: float
    measured: str


@dataclass
class Minimum:
    """What a pace has to be measured over"""

    seconds: float
    percent: float


CHARGE_MINIMUM = Minimum(3 * HOUR, 3)
# Smaller drops can be a voltage-based reading under load (RISE_PERCENT)
USE_MINIMUM = Minimum(HOUR / 2, RISE_PERCENT)


# ---------- The samples ----------


def parse_samples(text: str) -> list[Sample]:
    """The lines of samples.csv; broken ones are left out (a hard power-off
    can leave the last append as NUL bytes)."""
    samples: list[Sample] = []
    for row in csv.reader(io.StringIO(text)):
        if len(row) != 4:
            continue
        stamp, state, percent, key = row
        try:
            samples.append(Sample(float(stamp), key, float(percent), state))
        except ValueError:
            continue
    return samples


def format_samples(samples: list[Sample]) -> str:
    out = io.StringIO()
    writer = csv.writer(out, lineterminator="\n")
    for sample in samples:
        writer.writerow([int(sample.time), sample.state, f"{sample.percent:g}", sample.key])
    return out.getvalue()


def parse_devices(text: str, now: float) -> list[Sample]:
    """The devices passed in, as samples taken now; anything else is an error"""
    devices = cast(list[dict[str, object]], json.loads(text))
    samples: list[Sample] = []
    for device in devices:
        key = device["key"]
        percent = device["percent"]
        state = STATES[cast(str, device["state"])]
        if not isinstance(key, str) or not isinstance(percent, int | float):
            raise ValueError(f"not a device: {device}")
        samples.append(Sample(now, key, float(percent), state))
    return samples


def new_samples(history: list[Sample], devices: list[Sample]) -> list[Sample]:
    """The devices whose charge or state changed since their last sample"""
    last: dict[str, Sample] = {}
    for sample in history:
        last[sample.key] = sample
    changed: list[Sample] = []
    for device in devices:
        previous = last.get(device.key)
        if previous is None or previous.percent != device.percent or previous.state != device.state:
            changed.append(device)
    return changed


def recent(samples: list[Sample], now: float) -> list[Sample]:
    cutoff = now - KEEP_DAYS * DAY
    return [sample for sample in samples if sample.time >= cutoff]


# ---------- The times awake ----------


def parse_awake(text: str) -> list[Awake]:
    """The lines of awake.csv; broken ones are left out, as in parse_samples()"""
    times: list[Awake] = []
    for row in csv.reader(io.StringIO(text)):
        if len(row) != 3:
            continue
        start, end, key = row
        try:
            times.append(Awake(float(start), float(end), key))
        except ValueError:
            continue
    return times


def format_awake(times: list[Awake]) -> str:
    out = io.StringIO()
    writer = csv.writer(out, lineterminator="\n")
    for awake in times:
        writer.writerow([int(awake.start), int(awake.end), awake.key])
    return out.getvalue()


def parse_answers(text: str) -> dict[str, float]:
    """When each device passed in last answered, by key, where that's known"""
    devices = cast(list[dict[str, object]], json.loads(text))
    answers: dict[str, float] = {}
    for device in devices:
        key = cast(str, device["key"])
        answered = device["answered"]
        if not isinstance(answered, int | float):
            raise ValueError(f"not a time: {answered}")
        if answered > 0:
            answers[key] = float(answered)
    return answers


def add_answer(times: list[Awake], key: str, answered: float) -> list[Awake]:
    """The times with one more answer: it extends the device's last time
    awake, or starts a new one after more than AWAKE_GAP"""
    own = [awake for awake in times if awake.key == key]
    if own == []:
        return [*times, Awake(answered, answered, key)]
    last = own[-1]
    if answered <= last.end:
        return times
    if answered - last.end > AWAKE_GAP:
        return [*times, Awake(answered, answered, key)]
    extended = Awake(last.start, answered, key)
    return [extended if awake is last else awake for awake in times]


# ---------- The charge really left ----------


def charge_left(key: str, percent: float, state: str) -> float:
    """The reported percent through the device's curve for the state (a
    letter of STATES), unchanged without one"""
    curve = CURVES.get(key, {}).get(state)
    if curve is None:
        return percent
    for (low, low_left), (high, high_left) in itertools.pairwise(curve):
        if low <= percent <= high:
            share = (percent - low) / (high - low)
            return low_left + share * (high_left - low_left)
    # Outside 0 to 100
    return percent


def charges_left(devices: list[Sample]) -> dict[str, dict[str, float | str]]:
    """The reported percent, the state and the charge really there of the
    devices that have a curve for their state, by key"""
    found: dict[str, dict[str, float | str]] = {}
    for device in devices:
        if device.state not in CURVES.get(device.key, {}):
            continue
        left = round(charge_left(device.key, device.percent, device.state), 1)
        found[device.key] = {"reported": device.percent, "state": STATE_NAMES[device.state], "left": left}
    return found


def with_charge_left(stretch: list[Sample]) -> list[Sample]:
    converted: list[Sample] = []
    for sample in stretch:
        left = charge_left(sample.key, sample.percent, sample.state)
        converted.append(Sample(sample.time, sample.key, left, sample.state))
    return converted


# ---------- The estimate ----------


def charges(samples: list[Sample]) -> list[list[Sample]]:
    """One device's samples, oldest first, cut into the stretches between
    two charges: no charging sample in them, no rise of RISE_PERCENT"""
    stretches: list[list[Sample]] = []
    current: list[Sample] = []
    for sample in samples:
        is_charged = sample.state == CHARGING
        has_risen = current != [] and sample.percent >= current[-1].percent + RISE_PERCENT
        if is_charged or has_risen:
            if current:
                stretches.append(current)
            current = []
        if not is_charged:
            current.append(sample)
    if current:
        stretches.append(current)
    return stretches


def pace(first: Sample, percent: float, until: float, minimum: Minimum) -> float:
    """Percent per second from the first sample to `percent` at `until`,
    0 while that's too little to tell"""
    used = first.percent - percent
    elapsed = until - first.time
    if elapsed < minimum.seconds or used < minimum.percent:
        return 0
    return used / elapsed


def uses(stretch: list[Sample]) -> list[list[Sample]]:
    """A stretch between two charges, cut where the charge stayed the same
    or wasn't read for longer than USE_GAP"""
    found: list[list[Sample]] = []
    current: list[Sample] = []
    for sample in stretch:
        is_after_gap = current != [] and sample.time - current[-1].time > USE_GAP
        if is_after_gap:
            found.append(current)
            current = []
        current.append(sample)
    if current != []:
        found.append(current)
    return found


def recent_pace(stretch: list[Sample], now: float) -> float:
    """The pace of the last use long enough to tell, 0 without one within
    USE_MAX_AGE"""
    for use in reversed(uses(stretch)):
        last = use[-1]
        if now - last.time > USE_MAX_AGE:
            return 0
        use_pace = pace(use[0], last.percent, last.time, USE_MINIMUM)
        if use_pace > 0:
            return use_pace
    return 0


def average_estimate(stretches: list[list[Sample]], now: float) -> Estimate | None:
    """At the pace since the last charge, else of the charge before"""
    *earlier, current = stretches
    percent = current[-1].percent
    current_pace = pace(current[0], percent, now, CHARGE_MINIMUM)
    if current_pace > 0:
        return Estimate(percent / current_pace, current_pace, "now")
    for stretch in reversed(earlier):
        last = stretch[-1]
        earlier_pace = pace(stretch[0], last.percent, last.time, CHARGE_MINIMUM)
        if earlier_pace > 0:
            return Estimate(percent / earlier_pace, earlier_pace, "before")
    return None


def estimate(samples: list[Sample], now: float) -> Estimate | None:
    """How long one device lasts, from its samples, oldest first: the
    shorter of the average and the recent estimate. None unless it drains
    now and a pace is known"""
    if samples == [] or samples[-1].state != DRAINING:
        return None
    # Cut by the reported percent: a small recovery of the voltage can be
    # a big step of the charge really left
    stretches = [with_charge_left(stretch) for stretch in charges(samples)]
    average = average_estimate(stretches, now)
    current = stretches[-1]
    use_pace = recent_pace(current, now)
    if use_pace == 0:
        return average
    recent_use = Estimate(current[-1].percent / use_pace, use_pace, "use")
    if average is not None and average.left <= recent_use.left:
        return average
    return recent_use


def estimates(samples: list[Sample], keys: list[str], now: float) -> dict[str, Estimate]:
    found: dict[str, Estimate] = {}
    for key in keys:
        own = [sample for sample in samples if sample.key == key]
        result = estimate(own, now)
        if result is not None:
            found[key] = result
    return found


# ---------- Files ----------


def save(path: Path, text: str) -> None:
    temp = path.with_suffix(".tmp")
    temp.write_text(text)
    temp.replace(path)


def read_samples() -> list[Sample]:
    try:
        return parse_samples(SAMPLES.read_text())
    except OSError:
        return []


def record(devices: list[Sample], now: float) -> list[Sample]:
    """Appends what changed, drops what's too old, and returns all samples"""
    STATE.mkdir(parents=True, exist_ok=True)
    with LOCK.open("w") as lock:
        # The daemon runs one at a time, but a restart can overlap the last
        fcntl.flock(lock, fcntl.LOCK_EX)
        history = read_samples()
        kept = recent(history, now)
        changed = new_samples(kept, devices)
        if len(kept) < len(history):
            save(SAMPLES, format_samples(kept + changed))
        elif changed:
            with SAMPLES.open("a") as samples_file:
                samples_file.write(format_samples(changed))
        return kept + changed


def record_awake(answers: dict[str, float], now: float) -> None:
    """Adds the answers to awake.csv and drops what's too old"""
    STATE.mkdir(parents=True, exist_ok=True)
    with LOCK.open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        try:
            history = parse_awake(AWAKE.read_text())
        except FileNotFoundError:
            # The first answer ever
            history = []
        cutoff = now - KEEP_DAYS * DAY
        times = [awake for awake in history if awake.end >= cutoff]
        for key, answered in answers.items():
            # Whole seconds, as in the file: the same answer isn't a new one
            times = add_answer(times, key, int(answered))
        if times != history:
            save(AWAKE, format_awake(times))


def main(args: list[str]) -> int:
    if len(args) != 1:
        print(__doc__, file=sys.stderr)
        return 2
    now = time.time()
    try:
        devices = parse_devices(args[0], now)
        answers = parse_answers(args[0])
    except (ValueError, KeyError, TypeError) as error:
        print(f"device-battery-log.py: {error}", file=sys.stderr)
        print(__doc__, file=sys.stderr)
        return 2
    samples = record(devices, now)
    record_awake(answers, now)
    keys = [device.key for device in devices]
    found = estimates(samples, keys, now)
    output = {
        "charges": charges_left(devices),
        "estimates": {key: vars(value) for key, value in found.items()},
    }
    print(json.dumps(output))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
