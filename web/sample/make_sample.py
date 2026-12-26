"""Create the original silent phase diagram. Optional, not part of site builds.

python make_sample.py path/to/CJK-font.ttf
Requires Python, NumPy, Pillow and FFmpeg with libx264. No external footage.
The lunar surface and stars are illustrative, not observational data.
"""
import math
import random
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory

import numpy as np
from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).resolve().parent
W, H, FPS = 768, 432, 12
PHASES = [('峨眉月', 'WAXING CRESCENT', 136), ('上弦月', 'FIRST QUARTER', 90),
          ('满月', 'FULL MOON', 0), ('下弦月', 'LAST QUARTER', -90)]
rng = random.Random(219)
cx, cy, radius = 535, 207, 120
Y, X = np.mgrid[:H, :W]
r = np.hypot(X-cx, Y-cy)
sky = (np.array([9, 17, 44]) + np.exp(-r[...,None]**2/70000)*[32, 43, 99]
       + (Y[...,None]/H)**2*[11, 6, 22])
base = Image.fromarray(sky.astype('uint8'))
pen = ImageDraw.Draw(base)
for _ in range(190):
    x, y = rng.randrange(W), rng.randrange(H)
    if x < 335 and 75 < y < 325:
        continue
    v = rng.randint(86, 205)
    pen.ellipse((x,y,x+1,y+1),fill=(v,v,v+36))
for x,y in [(351,98),(715,286),(229,69),(399,327),(656,87)]:
    pen.polygon([(x,y-7),(x+2,y-1),(x+6,y),(x+1,y+1),
                 (x,y+7),(x-1,y+1),(x-6,y),(x-2,y-1)],fill='#c0d7ff')
for a in (142,163):
    pen.ellipse((cx-a,cy-a,cx+a,cy+a),outline='#404f79')
# A sphere with a fixed, procedurally shaded surface and directional light.
u,v=(X-cx)/radius,(Y-cy)/radius
z=np.sqrt(np.maximum(0,1-u*u-v*v))
rock=np.ones((H,W))
for _ in range(110):
    x,y=rng.uniform(-1,1),rng.uniform(-1,1)
    rad=rng.uniform(.025,.24)
    dist=np.hypot(u-x,v-y)
    rock-=rng.uniform(.02,.12)*np.clip((rad-dist)*60,0,1)
    rock+=.035*np.exp(-((dist-rad)/.014)**2)
rock+=np.random.default_rng(21).normal(0,.024,(H,W))
fonts={size:ImageFont.truetype(sys.argv[1],size) for size in [17,19,22,66]}


def frame(i, name, english, deg):
    a=math.radians(deg)
    light=np.maximum(0,u*math.sin(a)+z*math.cos(a))**.38
    surface=rock[...,None]*([41,53,94]+light[...,None]*[230,207,147])
    arr=np.array(base)
    arr[r<=radius]=np.clip(surface[r<=radius],0,255)
    img=Image.fromarray(arr)
    d=ImageDraw.Draw(img)
    d.ellipse((cx-radius,cy-radius,cx+radius,cy+radius),outline='#96abd0')
    d.text((52,76),'月相手记    /    0'+str(i+1),font=fonts[22],fill='#accfff')
    d.line((53,136,98,136),fill='#82bfff',width=4)
    d.text((48,151),name,font=fonts[66],fill='white',stroke_width=1)
    d.text((53,255),english,font=fonts[19],fill='#b4c9ef')
    for j in range(4):
        x=53+j*167
        d.text((x,354),f'00:0{3*j}',font=fonts[17],fill='white' if i==j else '#91a4ce')
        d.line((x,392,x+158,392),fill='#465987',width=4)
    return img


def make(tmp):
    outline=''.join(f'00:0{i*3} {p[0]}\n' for i,p in enumerate(PHASES))
    meta=tmp/'input.ffmeta'
    # Intentionally omit the second chapter and delay the last by one second.
    meta.write_text(';FFMETADATA1\n'+''.join(
        f'[CHAPTER]\nTIMEBASE=1/1000\nSTART={a*1000}\nEND={b*1000}\ntitle={PHASES[i][0]}\n'
        for a,b,i in [(0,6,0),(6,10,2),(10,12,3)]),encoding='utf8')
    # Older chapter readers assume a 1 kHz movie clock for Nero timestamps.
    # Keep that clock explicit across FFmpeg releases without changing AV clocks.
    cmd=['ffmpeg','-v','error','-f','rawvideo','-pix_fmt','rgb24','-s',f'{W}x{H}',
         '-framerate',str(FPS),'-i','pipe:0','-f','lavfi','-i','anullsrc=r=48000:cl=mono:d=12',
         '-i',str(meta),'-map','0:v','-map','1:a','-map_chapters','2','-c:v','libx264',
         '-g',str(3*FPS),'-pix_fmt','yuv420p','-bf','2','-crf','19','-threads','1',
         '-c:a','aac','-movie_timescale','1000','-movflags','+faststart',str(tmp/'moon.mp4')]
    with subprocess.Popen(cmd,stdin=subprocess.PIPE) as proc:
        for i,p in enumerate(PHASES):
            img=frame(i,*p)
            for j in range(3*FPS):
                f=img.copy()
                d=ImageDraw.Draw(f)
                x=53+i*167
                d.line((x,392,x+158*(j+1)/(3*FPS),392),fill='#93ddff',width=4)
                a=2*math.pi*(i+j/(3*FPS))/4-math.pi/2
                px,py=cx+163*math.cos(a),cy+163*math.sin(a)
                d.ellipse((px-5,py-5,px+5,py+5),fill='#a9ecff')
                proc.stdin.write(f.tobytes())
        proc.stdin.close()
        if proc.wait():
            raise RuntimeError('FFmpeg failed')
    (HERE/'moon.mp4').write_bytes((tmp/'moon.mp4').read_bytes())
    (HERE/'moon.txt').write_text(outline,encoding='utf8')


with TemporaryDirectory() as folder:
    make(Path(folder))
