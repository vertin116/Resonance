import unittest
from simulator import choose


def phone(uid, booted=False):
    return dict(name="iPhone 16", udid=uid, isAvailable=True,
                state="Booted" if booted else "Shutdown")


PREFIX = "com.apple.CoreSimulator.SimRuntime."


class SimulatorTests(unittest.TestCase):
    def test_newest_runtime_numerically(self):
        self.assertEqual(choose({
            PREFIX + "iOS-18-10": [phone("new")],
            PREFIX + "iOS-18-9": [phone("old", True)],
        }), "new")

    def test_booted_preferred_on_same_runtime(self):
        self.assertEqual(choose({PREFIX + "iOS-26-0": [
            phone("a", True), phone("b")
        ]}), "a")

    def test_incompatible_or_missing(self):
        with self.assertRaisesRegex(ValueError, "No available iPhone"):
            choose({
                PREFIX + "iOS-17-5": [phone("old")],
                PREFIX + "tvOS-26-0": [phone("wrong")],
                PREFIX + "iOS-26-0": [
                    dict(phone("pad"), name="iPad"),
                    dict(phone("offline"), isAvailable=False),
                    dict(phone("unknown"), udid=""),
                ],
            })

    def test_empty(self):
        with self.assertRaises(ValueError):
            choose({})
