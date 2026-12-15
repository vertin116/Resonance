"""Synthetic stereo tones, standalone generation with the audio_fixtures.py toolchain."""
import base64
import json
from pathlib import Path
from subprocess import run
import tempfile
import imageio_ffmpeg
from mutagen.flac import Picture
from mutagen.oggvorbis import OggVorbis
from mutagen.oggopus import OggOpus

root = Path(__file__).resolve().parents[1]
samples = {}
with tempfile.TemporaryDirectory() as folder:
    for codec, rate, reader in [('vorbis',44100,OggVorbis), ('opus',48000,OggOpus)]:
        file = Path(folder) / (codec + '.ogg')
        def generate(source, *arguments):
            run([imageio_ffmpeg.get_ffmpeg_exe(), '-loglevel', 'error', '-f', 'lavfi',
                 '-i', source, *arguments], check=True)
        generate(f'sine=frequency=440:duration=1:sample_rate={rate}', '-ac','2',
                 '-c:a','lib'+codec,'-b:a','64000',str(file))
        song = reader(file)
        song['title'] = '微光'
        song['Artist'] = ['岸','River']
        song['album'] = '月出'
        song['albumartist'] = '合奏'
        song['date'] = '2025-10-12'
        song['tracknumber'] = '3/10'
        song['genre'] = 'Tone'
        song['lyrics'] = '风吹过'
        if codec == 'vorbis':
            png = Path(folder) / 'cover.png'
            generate('color=c=0xf49565:s=160x160','-frames:v','1',str(png))
            pic = Picture()
            pic.type = 3
            pic.mime = 'image/png'
            pic.data = png.read_bytes()
            song['metadata_block_picture'] = base64.b64encode(pic.write()).decode()
        song.save(padding=lambda _: 0)
        samples[file.name] = base64.b64encode(file.read_bytes()).decode()
(root / 'Tests/OggFixtures.json').write_text(json.dumps(samples, indent=2)+'\n',encoding='utf8')
