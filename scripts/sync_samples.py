"""Self-authored pulse train. Regenerate using imageio-ffmpeg 0.6.0."""
import base64, json, math, struct, tempfile, wave, subprocess
from pathlib import Path
import imageio_ffmpeg

with tempfile.TemporaryDirectory() as tmp:
    src = Path(tmp) / "pulse.wav"
    with wave.open(str(src),"wb") as out:
        out.setparams((1,2,48000,0,"NONE",""))
        out.writeframes(b"".join(struct.pack("<h",int(21000*math.sin(i*math.pi/24)) if any(
            start <= i < start+2400 for start in [12000,48000,84000]) else 0) for i in range(96000)))
    files = {src.name:base64.b64encode(src.read_bytes()).decode()}
    for name,codec in [("a.mp3","libmp3lame"),("b.flac","flac"),("c.aac","aac"),("d.m4a","alac"),
                       ("vorbis.ogg","libvorbis"),("opus.ogg","libopus"),("e.m4a","aac")]:
        dest = src.with_name(name)
        subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(),"-loglevel","error","-i",str(src),"-c:a",codec,str(dest)],check=True)
        files[name] = base64.b64encode(dest.read_bytes()).decode()
    Path("Tests/SyncSamples.json").write_text(json.dumps(files,indent=1)+"\n",encoding="utf8")
