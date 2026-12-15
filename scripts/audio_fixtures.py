"""Generate XCTest-only audio using imageio-ffmpeg 0.6.0 and mutagen 1.47.0."""
import base64
import json
from pathlib import Path
from subprocess import run
import tempfile

import imageio_ffmpeg
from mutagen.mp4 import MP4, MP4Cover

root = Path(__file__).resolve().parents[1]
ffmpeg = imageio_ffmpeg.get_ffmpeg_exe()
samples = {}
with tempfile.TemporaryDirectory() as tmp:
    cover = Path(tmp) / "sun.png"
    run([ffmpeg, "-loglevel", "error", "-f", "lavfi", "-i",
         "color=c=0x145268:s=200x200,drawbox=x=50:y=50:w=100:h=100:color=0xffba60:t=fill",
         "-frames:v", "1", str(cover)], check=True)
    for index, (name, codec) in enumerate([
        ("Wave.mp3", "libmp3lame"), ("Forest.flac", "flac"), ("Morning.aac", "aac"),
        ("Cloud.m4a", "aac"), ("Blue.m4a", "alac"), ("Field.aiff", "pcm_s16be")
    ]):
        file = Path(tmp) / name
        run([ffmpeg, "-loglevel", "error", "-f", "lavfi", "-i",
             f"sine=frequency={330+index*55}:duration=0.45:sample_rate=16000",
             "-c:a", codec, "-map_metadata", "-1", *(
                 ["-write_id3v2", "0"] if name.endswith(".aiff") else []), str(file)], check=True)
        if name == "Cloud.m4a":
            tags = MP4(file)
            tags["\xa9nam"] = ["海边日出"]
            tags["\xa9ART"] = ["共鸣工作室"]
            tags["\xa9alb"] = ["潮汐"]
            tags["\xa9lyr"] = ["远山浮出海面"]
            tags["\xa9day"] = ["2026"]
            tags["trkn"] = [(2, 6)]
            tags["covr"] = [MP4Cover(cover.read_bytes(), imageformat=MP4Cover.FORMAT_PNG)]
            tags.save(padding=lambda _: 0)
        samples[name] = base64.b64encode(file.read_bytes()).decode()
(root / "Tests/AudioFixtures.json").write_text(json.dumps(samples, indent=2) + "\n", encoding="utf-8")
