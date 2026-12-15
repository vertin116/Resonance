"""Select an available iPhone from xcrun simctl list devices available -j."""
import json
import re
import sys


def choose(devices):
    candidates = []
    for runtime, entries in devices.items():
        match = re.fullmatch(r"com\.apple\.CoreSimulator\.SimRuntime\.iOS-(\d+(?:-\d+)*)", runtime)
        if not match:
            continue
        version = tuple(map(int, match[1].split("-")))
        if version[0] < 18:
            continue
        for entry in entries:
            if (entry.get("isAvailable") and entry.get("name", "").startswith("iPhone")
                    and entry.get("udid")):
                candidates.append((version, entry.get("state") == "Booted", entry["udid"]))
    if not candidates:
        raise ValueError("No available iPhone simulator running iOS 18 or later")
    return max(candidates)[2]


if __name__ == "__main__":
    try:
        print(choose(json.load(sys.stdin)["devices"]))
    except ValueError as error:
        sys.exit(str(error))
