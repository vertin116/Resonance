"""Attach metadata to the generated SyncTests pulses only. Requires mutagen 1.47."""
import base64, json, tempfile
from pathlib import Path
from mutagen import File
from mutagen.id3 import TXXX

folder = Path(__file__).resolve().parents[1]/"Tests"
original = json.loads((folder/"SyncSamples.json").read_text())
results = {}
with tempfile.TemporaryDirectory() as d:
    for name in ["a.mp3","d.m4a","b.flac","vorbis.ogg","opus.ogg"]:
        url = Path(d)/name
        url.write_bytes(base64.b64decode(original[name]))
        audio = File(url)
        if audio.tags is None:
            audio.add_tags()
        for key, value in [("REPLAYGAIN_TRACK_GAIN","-4.00 dB"),("REPLAYGAIN_ALBUM_GAIN","-2 dB"),
                           ("REPLAYGAIN_TRACK_PEAK","0.75"),("REPLAYGAIN_ALBUM_PEAK","0.88")]:
            if name.endswith("mp3"):
                audio.tags.add(TXXX(encoding=3,desc=key,text=value))
            elif name.endswith("m4a"):
                audio["----:com.apple.iTunes:"+key.lower()] = [value.encode()]
            elif name=="opus.ogg":
                audio["R128_TRACK_GAIN"]="-2304"
                audio["R128_ALBUM_GAIN"]="-1792"
            else:
                audio[key]=value
        audio.save()
        results[name]=base64.b64encode(url.read_bytes()).decode()
(folder/"GainSamples.json").write_text(json.dumps(results,indent=2)+"\n",encoding="utf8")
