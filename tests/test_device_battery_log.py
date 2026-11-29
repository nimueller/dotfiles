# pyright: strict
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from helpers import load

log = load("config/quickshell/menus/device-battery-log.py")

HOUR = 3600
DAY = 86400
NOW = 1_800_000_000.0


def sample(hours_ago: float, percent: float, state: str = "d", key: str = "Mouse") -> object:
    return log.Sample(NOW - hours_ago * HOUR, key, percent, state)


class Samples(unittest.TestCase):
    def test_round_trip(self) -> None:
        samples = [sample(2, 80), sample(1, 79.5, "c", "Keyboard, wireless")]
        text = log.format_samples(samples)
        self.assertEqual(log.parse_samples(text), [log.Sample(NOW - 2 * HOUR, "Mouse", 80, "d"), samples[1]])

    def test_broken_lines_are_left_out(self) -> None:
        text = "1800000000,d,80,Mouse\n\0\0\0\nnot,a,number,Mouse\n"
        self.assertEqual(log.parse_samples(text), [log.Sample(NOW, "Mouse", 80, "d")])

    def test_parse_devices(self) -> None:
        text = '[{"key": "Mouse", "percent": 49, "state": "draining"}]'
        self.assertEqual(log.parse_devices(text, NOW), [log.Sample(NOW, "Mouse", 49, "d")])

    def test_unknown_state_is_an_error(self) -> None:
        with self.assertRaises(KeyError):
            log.parse_devices('[{"key": "Mouse", "percent": 49, "state": "flying"}]', NOW)

    def test_only_changes_are_new(self) -> None:
        history = [sample(5, 80), sample(1, 79)]
        devices = [sample(0, 79), sample(0, 50, "c", "Keyboard")]
        self.assertEqual(log.new_samples(history, devices), [devices[1]])

    def test_state_change_is_new(self) -> None:
        history = [sample(1, 79)]
        devices = [sample(0, 79, "c")]
        self.assertEqual(log.new_samples(history, devices), devices)

    def test_old_samples_go(self) -> None:
        old = sample((log.KEEP_DAYS + 1) * 24, 90)
        kept = sample((log.KEEP_DAYS - 1) * 24, 80)
        self.assertEqual(log.recent([old, kept], NOW), [kept])


class AwakeTimes(unittest.TestCase):
    def test_round_trip(self) -> None:
        times = [log.Awake(NOW, NOW + 600, "Mouse"), log.Awake(NOW, NOW, "Headset, wireless")]
        self.assertEqual(log.parse_awake(log.format_awake(times)), times)

    def test_broken_lines_are_left_out(self) -> None:
        text = "1800000000,1800000600,Mouse\n\0\0\0\nnot,numbers,Mouse\n"
        self.assertEqual(log.parse_awake(text), [log.Awake(NOW, NOW + 600, "Mouse")])

    def test_unknown_answers_are_left_out(self) -> None:
        text = '[{"key": "Mouse", "answered": 1800000000}, {"key": "Keyboard", "answered": 0}]'
        self.assertEqual(log.parse_answers(text), {"Mouse": NOW})

    def test_answer_extends_the_own_last_time(self) -> None:
        mouse = log.Awake(NOW, NOW + 120, "Mouse")
        headset = log.Awake(NOW, NOW + 120, "Headset")
        times = log.add_answer([mouse, headset], "Mouse", NOW + 240)
        self.assertEqual(times, [log.Awake(NOW, NOW + 240, "Mouse"), headset])

    def test_answer_after_a_gap_is_a_new_time(self) -> None:
        first = log.Awake(NOW, NOW, "Mouse")
        later = NOW + log.AWAKE_GAP + 1
        times = log.add_answer([first], "Mouse", later)
        self.assertEqual(times, [first, log.Awake(later, later, "Mouse")])

    def test_same_answer_changes_nothing(self) -> None:
        times = [log.Awake(NOW, NOW + 120, "Mouse")]
        self.assertEqual(log.add_answer(times, "Mouse", NOW + 120), times)


class Estimate(unittest.TestCase):
    def test_pace_since_unplugged(self) -> None:
        samples = [sample(30, 90, "c"), sample(24, 100), sample(12, 90), sample(1, 76)]
        estimate = log.estimate(samples, NOW)
        # 24 % in 24 hours: 1 % an hour, 76 hours left
        self.assertEqual(estimate.measured, "now")
        self.assertAlmostEqual(estimate.left, 76 * HOUR)
        self.assertAlmostEqual(estimate.pace * HOUR, 1)

    def test_not_while_charging(self) -> None:
        samples = [sample(24, 100), sample(12, 90), sample(1, 76, "c")]
        self.assertIsNone(log.estimate(samples, NOW))

    def test_not_while_unknown(self) -> None:
        samples = [sample(24, 100), sample(1, 76, "u")]
        self.assertIsNone(log.estimate(samples, NOW))

    def test_too_little_yet(self) -> None:
        samples = [sample(2, 100), sample(1, 95)]
        self.assertIsNone(log.estimate(samples, NOW))

    def test_too_little_used_yet(self) -> None:
        samples = [sample(10, 100), sample(1, 99)]
        self.assertIsNone(log.estimate(samples, NOW))

    def test_pace_of_the_charge_before(self) -> None:
        before = [sample(100, 100), sample(52, 52)]  # 1 % an hour
        samples = [*before, sample(50, 60, "c"), sample(1, 100)]
        estimate = log.estimate(samples, NOW)
        self.assertEqual(estimate.measured, "before")
        self.assertAlmostEqual(estimate.left, 100 * HOUR)

    def test_rise_is_a_charge_elsewhere(self) -> None:
        samples = [sample(100, 100), sample(20, 20), sample(10, 90), sample(0, 80)]
        estimate = log.estimate(samples, NOW)
        # Since the rise to 90: 10 % in 10 hours
        self.assertEqual(estimate.measured, "now")
        self.assertAlmostEqual(estimate.pace * HOUR, 1)

    def test_small_rise_is_the_same_charge(self) -> None:
        samples = [sample(20, 100), sample(10, 88), sample(5, 90), sample(0, 80)]
        estimate = log.estimate(samples, NOW)
        self.assertAlmostEqual(estimate.pace * HOUR, 1)

    def test_faster_last_use_counts(self) -> None:
        # 60 % in 88 hours on average, but 12 % in the last hour
        use = [sample(1, 22), sample(0.75, 19), sample(0.5, 16), sample(0.25, 13), sample(0, 10)]
        estimate = log.estimate([sample(88, 70), *use], NOW)
        self.assertEqual(estimate.measured, "use")
        self.assertAlmostEqual(estimate.pace * HOUR, 12)
        self.assertAlmostEqual(estimate.left, 10 / 12 * HOUR)

    def test_slower_last_use_does_not_count(self) -> None:
        # 50 % in 5 hours on average, 5 % in the last hour
        use = [sample(1, 55), sample(0.75, 54), sample(0.5, 53), sample(0.25, 51), sample(0, 50)]
        estimate = log.estimate([sample(5, 100), *use], NOW)
        self.assertEqual(estimate.measured, "now")
        self.assertAlmostEqual(estimate.left, 5 * HOUR)

    def test_last_use_without_an_average(self) -> None:
        use = [sample(1, 100), sample(0.75, 97), sample(0.5, 94), sample(0.25, 91), sample(0, 88)]
        estimate = log.estimate(use, NOW)
        self.assertEqual(estimate.measured, "use")

    def test_last_use_counts_after_a_night(self) -> None:
        use = [sample(11, 37), sample(10.75, 34), sample(10.5, 31), sample(10.25, 28), sample(10, 25)]
        estimate = log.estimate([sample(88, 49), *use, sample(0, 22)], NOW)
        self.assertEqual(estimate.measured, "use")
        self.assertAlmostEqual(estimate.left, 22 / 12 * HOUR)

    def test_old_use_does_not_count(self) -> None:
        use = [sample(31, 37), sample(30.75, 34), sample(30.5, 31), sample(30.25, 28), sample(30, 25)]
        estimate = log.estimate([sample(88, 49), *use, sample(0, 22)], NOW)
        self.assertEqual(estimate.measured, "now")

    def test_small_drop_is_no_use(self) -> None:
        dip = [sample(0.75, 54), sample(0.5, 52), sample(0.25, 51), sample(0, 50)]
        estimate = log.estimate([sample(88, 60), *dip], NOW)
        self.assertEqual(estimate.measured, "now")

    def test_short_drop_is_no_use(self) -> None:
        drop = [sample(0.25, 60), sample(0, 50)]
        estimate = log.estimate([sample(88, 70), *drop], NOW)
        self.assertEqual(estimate.measured, "now")

    def test_use_before_a_charge_does_not_count(self) -> None:
        use = [sample(5, 22), sample(4.75, 19), sample(4.5, 16), sample(4.25, 13), sample(4, 10)]
        samples = [sample(88, 49), *use, sample(3.5, 20, "c"), sample(1, 100)]
        estimate = log.estimate(samples, NOW)
        self.assertEqual(estimate.measured, "before")

    def test_estimates_by_key(self) -> None:
        samples = [sample(24, 100), sample(1, 76), sample(24, 100, key="Keyboard")]
        found = log.estimates(samples, ["Mouse", "Keyboard", "Headset"], NOW)
        self.assertEqual(list(found), ["Mouse"])


class Record(unittest.TestCase):
    def setUp(self) -> None:
        self.folder = tempfile.TemporaryDirectory()
        state = Path(self.folder.name)
        patches = [
            mock.patch.object(log, "STATE", state),
            mock.patch.object(log, "SAMPLES", state / "samples.csv"),
            mock.patch.object(log, "AWAKE", state / "awake.csv"),
            mock.patch.object(log, "LOCK", state / "lock"),
        ]
        for patch in patches:
            patch.start()
            self.addCleanup(patch.stop)
        self.samples = state / "samples.csv"
        self.awake = state / "awake.csv"

    def tearDown(self) -> None:
        self.folder.cleanup()

    def test_appends_changes(self) -> None:
        log.record([log.Sample(NOW, "Mouse", 80, "d")], NOW)
        log.record([log.Sample(NOW + 60, "Mouse", 80, "d")], NOW + 60)
        log.record([log.Sample(NOW + 120, "Mouse", 79, "d")], NOW + 120)
        self.assertEqual(self.samples.read_text(), "1800000000,d,80,Mouse\n1800000120,d,79,Mouse\n")

    def test_drops_old_samples(self) -> None:
        self.samples.write_text(f"{int(NOW - (log.KEEP_DAYS + 1) * DAY)},d,90,Mouse\n{int(NOW - DAY)},d,85,Mouse\n")
        log.record([log.Sample(NOW, "Mouse", 80, "d")], NOW)
        self.assertEqual(self.samples.read_text(), f"{int(NOW - DAY)},d,85,Mouse\n1800000000,d,80,Mouse\n")

    def test_records_times_awake(self) -> None:
        log.record_awake({"Mouse": NOW + 0.4}, NOW)
        log.record_awake({"Mouse": NOW + 120.7}, NOW + 121)
        self.assertEqual(self.awake.read_text(), "1800000000,1800000120,Mouse\n")

    def test_drops_old_times_awake(self) -> None:
        old = int(NOW - (log.KEEP_DAYS + 1) * DAY)
        self.awake.write_text(f"{old},{old},Mouse\n")
        log.record_awake({"Mouse": NOW}, NOW)
        self.assertEqual(self.awake.read_text(), "1800000000,1800000000,Mouse\n")


if __name__ == "__main__":
    unittest.main()
