"""Build a short original motion and sound check. No network or live devices."""
from pathlib import Path
import subprocess
import tempfile
import wave

def build(dest):
    import numpy as np
    from PIL import Image, ImageDraw
    rate, seconds, fps = 24000, 24, 24
    rng = np.random.default_rng(235)
    track = np.zeros(rate*seconds)
    pitches = [220,247,294,330,370,440,494,587,659,740,880]
    for i in range(seconds*8):
        start = i*rate//8
        t = np.arange(min(rate//2,len(track)-start))/rate
        freq = rng.choice(pitches) * (0.5 if i%4==0 else 1)
        for k in (1,2,3,4):
            track[start:start+len(t)] += (np.sin(2*np.pi*freq*k*t) *
                (1-np.exp(-400*t))*np.exp(-t*(6+2*k))*rng.uniform(.1,.6)/k)
        track[start:start+len(t)] += rng.normal(0, .07, len(t))*np.exp(-t*45)
    track *= .55 / np.max(np.abs(track))
    with tempfile.TemporaryDirectory() as tmp:
        wav=Path(tmp)/'cue.wav'
        with wave.open(str(wav),'wb') as w:
            w.setparams((1,2,rate,0,'NONE',''))
            w.writeframes((track*32767).astype('<i2').tobytes())
        out=dest.with_suffix('.part.mp4')
        proc=subprocess.Popen(['ffmpeg','-loglevel','error','-y','-f','rawvideo','-pixel_format','rgb24',
            '-video_size','960x540','-framerate',str(fps),'-i','pipe:0','-i',str(wav),
            '-c:v','libx264','-threads','3','-preset','veryfast','-pix_fmt','yuv420p','-c:a','aac',
            '-movflags','+faststart',str(out)],stdin=subprocess.PIPE)
        try:
            order=[0,2,1,0,1,2,0,2,1,2,0,1]
            for n in range(seconds*fps):
                t=n/fps
                im=Image.new('RGB',(960,540),'#0d151e')
                d=ImageDraw.Draw(im)
                d.text((54,38),'REVERSE ANGLE                                     SOUND CHECK      %02d' % int(t),fill='#aabccc',font_size=20)
                d.line((54,83,906,83),fill='#384355',width=2)
                d.text((480,435),'Follow the gold light',anchor='mm',fill='#ecedee',font_size=32)
                for j,x in enumerate([175,480,785]):
                    active=order[int(t//2)]==j
                    if active:
                        for radius in range(132,55,-4):
                            a=((132-radius)/76)**2
                            d.circle((x,250),radius,fill=(int(13+125*a),int(21+69*a),int(30+12*a)))
                    d.circle((x,250),54,fill='#f9c869' if active else '#243344')
                    if active:
                        d.circle((x,250),int(64+12*(t*2%1)),outline='#f9c869',width=2)
                        d.circle((x,250),6,fill='#172333')
                d.rectangle((54,489,54+852*t/seconds,493),fill='#eeba59')
                proc.stdin.write(im.tobytes())
        finally:
            proc.stdin.close()
            if proc.wait(): raise RuntimeError("Could not encode rehearsal")
        out.replace(dest)

if __name__=='__main__':
    build(Path(__file__).resolve().parent.parent/'native'/'rehearsal.mp4')
