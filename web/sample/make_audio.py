"""Recreate the three synthetic inputs. Requires FFmpeg with the AAC encoder."""
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess

# A very fine movie clock makes a few seconds exercise the same limits
# as a multi-minute chapter. The incomplete track is intentional.
def generate(folder):
    with TemporaryDirectory() as tmp:
        for name, frequency, scale, labels in [
            ('take-a', 880, 1000, ['潮汐', '浪花', '归航']),
            ('take-b', 440, 1000, ['序章', '潮起', '归航']),
            ('damaged', 440, 1_000_000_000, ['序章']),
        ]:
            meta = Path(tmp)/'chapters.ffmeta'
            meta.write_text(';FFMETADATA1\n'+''.join(
                f'[CHAPTER]\nTIMEBASE=1/1\nSTART={a}\nEND={b}\ntitle={title}\n'
                for a,b,title in zip([0,1,4],[1,4,6],labels)), encoding='utf8')
            subprocess.run(['ffmpeg','-nostdin','-v','error','-f','lavfi','-i',
                f'sine=f={frequency}:r=22050:d=6','-i',meta,'-map','0:a',
                '-map_chapters','1','-c:a','aac','-b:a','24k','-movie_timescale',
                str(scale),'-movflags','+faststart',folder/(name+'.m4b')],check=True)


if __name__=='__main__':
    generate(Path(__file__).resolve().parent)
