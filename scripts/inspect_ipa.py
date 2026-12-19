"""Inspect an unsigned Resonance device package without extracting files."""
from hashlib import sha256
from pathlib import Path, PurePosixPath
import plistlib
import sys
import zipfile


def inspect(path):
    root = "Payload/Resonance.app/"
    with zipfile.ZipFile(path) as ipa:
        names = ipa.namelist()
        if len(names) != len(set(names)) or any(
            PurePosixPath(n).is_absolute() or ".." in PurePosixPath(n).parts
            or "\\" in n for n in names
        ):
            raise ValueError("Unsafe or duplicate ZIP entries")
        if ipa.testzip() is not None:
            raise ValueError("IPA CRC failure")
        info = plistlib.loads(ipa.read(root + "Info.plist"))
        for key, expected in {
            "CFBundleIdentifier": "dev.example.Resonance",
            "CFBundleExecutable": "Resonance",
            "CFBundlePackageType": "APPL",
            "MinimumOSVersion": "18.0",
            "DTPlatformName": "iphoneos",
        }.items():
            print(key, info.get(key))
            if info.get(key) != expected:
                raise ValueError(f"Unexpected {key}, expected {expected}")
        print("Version", info["CFBundleShortVersionString"], "build", info["CFBundleVersion"])
        if "audio" not in info.get("UIBackgroundModes", []):
            raise ValueError("Missing background audio mode")
        for name in ("Resonance", "Assets.car", "PrivacyInfo.xcprivacy",
                     "CodecLicenses.txt", "ZIPLicense.txt", "ResonanceLicense.txt",
                     "Frameworks/ogg.framework/ogg", "Frameworks/vorbis.framework/vorbis",
                     "Frameworks/opus.framework/opus"):
            if not ipa.getinfo(root + name).file_size:
                raise ValueError(f"Empty {name}")
        if any("/_CodeSignature/" in n or n.endswith(".mobileprovision") for n in names):
            raise ValueError("Unexpected signing resources")
        print("SDK", info.get("DTSDKName"), "entries", len(names))
    with path.open("rb") as source:
        digest = sha256()
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    print("SHA256", digest.hexdigest())


if __name__ == "__main__":
    inspect(Path(sys.argv[1]))
