"""Tag only the project's synthetic tones. Run with mutagen 1.47 and Pillow."""
import base64
from io import BytesIO
import json
from pathlib import Path
import tempfile
import wave

from mutagen import File
from mutagen.flac import Picture
from mutagen.id3 import APIC, USLT, TIT2, TPE1
from mutagen.mp4 import MP4Cover
from PIL import Image

tests = Path(__file__).resolve().parents[1] / "Tests"
samples = {}
for kind in ("AudioFixtures", "OggFixtures"):
    samples.update(json.loads((tests / f"{kind}.json").read_text(encoding="utf8")))
image = BytesIO()
Image.new("RGB", (64, 64), "#2385ab").save(image, format="PNG")
art = image.getvalue()
picture = Picture()
picture.type, picture.mime, picture.data = 3, "image/png", art
text = "[00:00.000]晨光 Morning\n[00:00.200]海"
output = {}
with tempfile.TemporaryDirectory() as tmp:
    for name in ("Wave.mp3", "Forest.flac", "Cloud.m4a", "Blue.m4a", "Field.aiff",
                 "Tone.wav", "vorbis.ogg", "opus.ogg"):
        path = Path(tmp) / name
        if name == "Tone.wav":
            with wave.open(str(path), "wb") as wav:
                wav.setparams((1, 2, 16000, 0, "NONE", "NONE"))
                wav.writeframes(bytes(16000))
        else:
            path.write_bytes(base64.b64decode(samples[name]))
        song = File(path)
        if song.tags is None:
            song.add_tags()
        if path.suffix in (".mp3", ".aiff", ".wav"):
            song.tags.add(TIT2(encoding=3, text=["晨光"]))
            song.tags.add(TPE1(encoding=3, text=["岸", "River"]))
            song.tags.add(USLT(encoding=3, lang="zho", text=text))
            for kind in (4, 3):
                song.tags.add(APIC(encoding=3, mime="image/png", type=kind, desc=str(kind), data=art))
        elif path.suffix == ".m4a":
            song["\xa9lyr"] = [text]
            song["covr"] = [MP4Cover(art, imageformat=MP4Cover.FORMAT_PNG)]
        else:
            song["lyrics"] = text
            if name == "Forest.flac":
                song.add_picture(picture)
            elif name == "opus.ogg":
                song["coverart"] = base64.b64encode(art).decode()
        song.save(padding=lambda _: 0)
        output[name] = base64.b64encode(path.read_bytes()).decode()
(tests / "ResourceFixtures.json").write_text(json.dumps(output, indent=2) + "\n", encoding="utf8")
