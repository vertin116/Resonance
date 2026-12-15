"""Windows preflight. Requires PyYAML and Pillow. Does not compile Swift."""
import json
from pathlib import Path
import plistlib
import re

from PIL import Image
import yaml

root = Path(__file__).resolve().parents[1]
project = yaml.safe_load((root / "project.yml").read_text("utf-8"))
workflow = yaml.safe_load((root / ".github/workflows/ios.yml").read_text("utf-8"))
assert project["options"]["deploymentTarget"]["iOS"] == "18.0"
assert project["schemes"]["Resonance"]["test"]["targets"] == ["ResonanceTests", "ResonanceUITests"]
assert project["targets"]["ResonanceTests"]["dependencies"] == [{"target": "Resonance"}]
for name, target in project["targets"].items():
    settings = target["settings"]["base"]
    assert settings["TARGETED_DEVICE_FAMILY"] == "1"
    assert settings["SWIFT_VERSION"] == "6.0"
    for source in target["sources"]:
        assert list((root / source["path"]).rglob("*.swift")), name
assert workflow["permissions"] == {"contents": "read"}
assert set(workflow["jobs"]) == {"verify"}
job = workflow["jobs"]["verify"]
assert job["runs-on"] == "macos-26"
assert job["if"] == "github.event.repository.visibility == 'public'"
assert workflow["concurrency"]["cancel-in-progress"] is True
assert set(workflow["on"]) == {"push", "pull_request", "workflow_dispatch"}
for step in job["steps"]:
    if "uses" in step:
        assert re.fullmatch(r"actions/[a-z-]+@[0-9a-f]{40}", step["uses"])
        action = step["uses"].split("@")[0]
        assert action in {"actions/checkout", "actions/cache", "actions/upload-artifact"}
        if action == "actions/checkout":
            assert step["with"]["persist-credentials"] is False
        else:
            assert "github.event_name != 'pull_request'" in step["if"]
            assert "github.ref == 'refs/heads/main'" in step["if"]
        if action == "actions/cache":
            assert step["with"]["path"] == "build/downloads/*.zip"
            assert "hashFiles('scripts/generate.sh')" in step["with"]["key"]

screenshots = root / "docs/screenshots"
assert {p.name for p in screenshots.iterdir()} == {
    "Library.png", "VinylPlaying.png", "JapaneseChinese.png",
    "SoundCenter.png", "GraphicEQ.png", "Spectrum.png",
}
for screenshot in screenshots.glob("*.png"):
    with Image.open(screenshot) as image:
        assert not image.getexif() and not image.text, screenshot
    with Image.open(screenshot) as image:
        image.verify()

resources = root / "Resonance/Resources"
assert (resources / "ResonanceLicense.txt").read_bytes() == (root / "LICENSE").read_bytes()
privacy = plistlib.loads((resources / "PrivacyInfo.xcprivacy").read_bytes())
assert not privacy["NSPrivacyTracking"]
assert "CA92.1" in privacy["NSPrivacyAccessedAPITypes"][0]["NSPrivacyAccessedAPITypeReasons"]
assets = resources / "Assets.xcassets"
for manifest in assets.rglob("Contents.json"):
    assert json.loads(manifest.read_text("utf-8"))["info"]["version"] == 1
icons = assets / "AppIcon.appiconset"
filename = json.loads((icons / "Contents.json").read_text("utf-8"))["images"][0]["filename"]
with Image.open(icons / filename) as icon:
    assert icon.size == (1024, 1024) and icon.mode == "RGB"
    icon.verify()
assert (assets / "AccentColor.colorset/Contents.json").is_file()
for path in [root / "README.md", *root.glob("docs/*.md")]:
    for link in re.findall(r"\]\(([^)]+)\)", path.read_text("utf-8")):
        if "://" not in link:
            assert (path.parent / link.split("#")[0]).exists(), (path, link)
print("OK: project settings, targets, workflow references, privacy, assets and local links")
