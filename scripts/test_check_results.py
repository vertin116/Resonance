import unittest
from check_results import check


class ResultsTests(unittest.TestCase):
    def setUp(self):
        self.summary = dict(result="Passed", totalTestCount=8, passedTests=8,
                            failedTests=0, skippedTests=0, expectedFailures=0)

    def test_all_passed(self):
        check(self.summary, 8)

    def test_missing_tests(self):
        with self.assertRaises(ValueError):
            check(self.summary, 9)

    def test_skipped_or_failed(self):
        for field in ("skippedTests", "failedTests", "expectedFailures"):
            with self.subTest(field=field), self.assertRaises(ValueError):
                check(dict(self.summary, **{field: 1}), 8)

    def test_non_passing_summary(self):
        with self.assertRaises(ValueError):
            check(dict(self.summary, result="Failed"), 8)
        with self.assertRaises(ValueError):
            check(dict(self.summary, passedTests=7), 7)
