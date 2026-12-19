"""Enforce complete, passing xcresult summaries in addition to xcodebuild exit status."""
import json
from pathlib import Path
import sys


def check(summary, minimum):
    total = summary["totalTestCount"]
    passed = summary["passedTests"]
    skipped = summary["skippedTests"]
    details = f"Tests: {passed}/{total} passed, {skipped} skipped, minimum {minimum}"
    if (summary["result"] != "Passed" or passed < minimum or passed != total
            or skipped or summary["failedTests"] or summary.get("expectedFailures", 0)):
        raise ValueError("Incomplete or unsuccessful test suite. " + details)
    return details


if __name__ == "__main__":
    print(check(json.loads(Path(sys.argv[1]).read_text(encoding="utf-8")), int(sys.argv[2])))
