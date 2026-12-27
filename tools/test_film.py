"""Build an eye test film and the key that says where the viewer should look.

python3 test_film.py <tears_of_steel_720p.mov> <empty folder>         lights, faces and a scene
python3 test_film.py <tears_of_steel_720p.mov> <empty folder> head    lights with the head turned and moved, then marked faces

Writes the film and <film name>.key.json. The app reads the key when it lies next to the film: it pauses at each pose and
shows the viewer's own face with the place to put it. Every light plays the note the app's own setup plays.
Source: Tears of Steel, (CC) Blender Foundation, mango.blender.org, CC BY 3.0.
"""
from pathlib import Path
import json
import subprocess
import sys
import tempfile
import urllib.request

WIDTH, HEIGHT, FPS = 1920, 1080, 24
LIGHT = 1.8
FIRST = [(.5, .5), (.12, .15), (.88, .5), (.12, .85), (.5, .15), (.88, .85), (.12, .5), (.5, .85), (.88, .15), (.3, .5), (.7, .5), (.5, .5)]
LAST = [(.12, .5), (.88, .5), (.5, .15), (.5, .85)]
SHOT = 2.5
# Source second, and where the crop puts the main face across the picture.
SHOTS = [(352.9, .2), (411.95, .8), (404.4, .2), (419.6, .8), (302.8, .8), (312.5, .2), (356.6, .2), (428.0, .8), (324.3, .2), (303.4 + 1.9, .8), (198.6, .2), (364.6, .8)]
SCENE = (22.0, 72.0)
SCENE_CUTS = (3, 18.25, 20.083, 23.625, 27.792, 29.125, 31.667, 34.667, 42.458, 47.917)
POSES = [(5, 'left'), (6, 'right'), (7, 'back')]
# Major pentatonic, C4 to E6, climbing across one row of lights. Chime.swift plays the same notes.
NOTES = [261.63, 293.66, 329.63, 392.0, 440.0, 523.25, 587.33, 659.25, 783.99, 880.0, 1046.5, 1174.66, 1318.51]
POSE_LIGHTS = [(.5, .5), (.15, .2), (.85, .8), (.85, .2), (.15, .8)]
MODEL = 'https://github.com/opencv/opencv_zoo/raw/main/models/face_detection_yunet/face_detection_yunet_2023mar.onnx'


def chime_track(path, chimes, seconds):
    import wave
    import numpy as np
    rate = 48000
    track = np.zeros((round(seconds * rate) + rate * 2, 2))
    t = np.arange(round(1.1 * rate)) / rate
    for at, note, x in chimes:
        tone = sum(gain * np.sin(2 * np.pi * note * ratio * t) * np.exp(-fall * t) for ratio, gain, fall in ((1, 1, 4.0), (2, .32, 6.5), (3.01, .1, 10.0)))
        tone *= np.minimum(1, t / .008) * .22
        tone[round(.19 * rate):] += .28 * tone[:-round(.19 * rate)]
        start = round(at * rate)
        for side, share in ((0, 1 - .7 * x), (1, .3 + .7 * x)):
            track[start:start + len(tone), side] += tone * share
    with wave.open(str(path), 'wb') as f:
        f.setnchannels(2)
        f.setsampwidth(2)
        f.setframerate(rate)
        f.writeframes((np.clip(track[:round(seconds * rate)], -1, 1) * 32767).astype('<i2').tobytes())


def main(source, out, plan='scene'):
    import cv2
    import numpy as np
    from PIL import Image, ImageDraw, ImageFont
    model = out / 'faces.onnx'
    urllib.request.urlretrieve(MODEL, model)
    film = cv2.VideoCapture(str(source))
    wide, tall = int(film.get(3)), int(film.get(4))
    finder = cv2.FaceDetectorYN.create(str(model), '', (wide, tall), .7)
    font = lambda size: ImageFont.truetype('DejaVuSerif.ttf', size)
    silent, movie = Path(out) / 'silent.mp4', Path(out) / ('Head test.mp4' if plan == 'head' else 'Screening test.mp4')
    pipe = subprocess.Popen(['ffmpeg', '-loglevel', 'error', '-y', '-f', 'rawvideo', '-pixel_format', 'bgr24', '-video_size', f'{WIDTH}x{HEIGHT}',
        '-framerate', str(FPS), '-i', 'pipe:0', '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '18', '-g', str(FPS), '-pix_fmt', 'yuv420p', str(silent)], stdin=subprocess.PIPE)
    clock, chimes, key, sound = 0, [], {'width': WIDTH, 'height': HEIGHT, 'lights': [], 'shots': [], 'faces': [], 'parts': [], 'cuts': [], 'cards': [], 'poses': []}, []

    def put(frame):
        nonlocal clock
        pipe.stdin.write(frame.tobytes())
        clock += 1

    def quiet(frames):
        sound.append((None, frames / FPS))

    def card(title, line, seconds=3):
        key['cuts'].append(clock / FPS)
        key['cards'].append(clock / FPS)
        im = Image.new('RGB', (WIDTH, HEIGHT), (18, 21, 24))
        d = ImageDraw.Draw(im)
        d.text((WIDTH / 2, HEIGHT / 2 - 50), title, font=font(76), fill=(245, 242, 234), anchor='mm')
        d.text((WIDTH / 2, HEIGHT / 2 + 50), line, font=font(44), fill=(240, 193, 112), anchor='mm')
        frame = np.asarray(im)[:, :, ::-1]
        for _ in range(int(seconds * FPS)):
            put(frame)
        quiet(int(seconds * FPS))

    def lights(points, part):
        held = round(LIGHT * FPS)
        key['parts'].append({'part': part, 'from': clock / FPS, 'to': (clock + held * len(points)) / FPS})
        for i, (x, y) in enumerate(points):
            chimes.append((clock / FPS, NOTES[round(i * (len(NOTES) - 1) / max(1, len(points) - 1))], x))
            key['cuts'].append(clock / FPS)
            key['lights'].append({'part': part, 'from': clock / FPS, 'to': (clock + held) / FPS, 'x': x, 'y': y})
            for n in range(held):
                frame = np.full((HEIGHT, WIDTH, 3), (24, 21, 18), np.uint8)
                at = (round(x * WIDTH), round(y * HEIGHT))
                cv2.circle(frame, at, round(70 - 44 * n / held), (112, 193, 240), 5, cv2.LINE_AA)
                cv2.circle(frame, at, 18, (112, 193, 240), -1, cv2.LINE_AA)
                cv2.circle(frame, at, 5, (255, 255, 255), -1, cv2.LINE_AA)
                put(frame)
        quiet(held * len(points))

    def faces(frame):
        found = finder.detect(frame)[1]
        return [] if found is None else [[float(v) for v in f[:4]] for f in found if f[2] > 40]

    def play(start, seconds, crop, part, mark=None):
        key['cuts'].append(clock / FPS)
        film.set(cv2.CAP_PROP_POS_MSEC, start * 1000)
        for n in range(round(seconds * FPS)):
            ok, frame = film.read()
            assert ok
            left, top, across, down = crop
            if n % 3 == 0:
                seen = [[(x - left) / across, (y - top) / down, w / across, h / down] for x, y, w, h in faces(frame)]
                key['faces'].append({'part': part, 't': clock / FPS, 'boxes': [b for b in seen if 0 < b[0] + b[2] / 2 < 1]})
            view = np.zeros((HEIGHT, WIDTH, 3), np.uint8)
            if top < 0:
                band = round(HEIGHT * tall / down)
                at = (HEIGHT - band) // 2
                view[at:at + band] = cv2.resize(frame, (WIDTH, band), interpolation=cv2.INTER_CUBIC)
            else:
                view = cv2.resize(frame[:, left:left + across], (WIDTH, HEIGHT), interpolation=cv2.INTER_CUBIC)
            if mark:
                at = (round(mark[0] * WIDTH), round(mark[1] * HEIGHT))
                cv2.circle(view, at, 26, (24, 21, 18), 12, cv2.LINE_AA)
                cv2.circle(view, at, 26, (112, 193, 240), 6, cv2.LINE_AA)
            put(view)
        sound.append((start, round(seconds * FPS) / FPS))

    def shots(card_line, title, chosen, mark):
        card(title, card_line)
        began, across = clock, round(tall * WIDTH / HEIGHT)
        for start, want in chosen:
            film.set(cv2.CAP_PROP_POS_MSEC, (start + SHOT / 2) * 1000)
            big = max(faces(film.read()[1]), key=lambda f: f[2] * f[3])
            left = min(wide - across, max(0, round(big[0] + big[2] / 2 - want * across)))
            x, y = (big[0] + big[2] / 2 - left) / across, (big[1] + big[3] / 2) / tall
            key['shots'].append({'from': clock / FPS, 'to': clock / FPS + SHOT, 'source': start, 'x': x, 'y': y})
            play(start, SHOT, (left, 0, across, tall), 2, (x, y) if mark else None)
        key['parts'].append({'part': 2, 'from': began / FPS, 'to': clock / FPS})

    if plan == 'head':
        card('Follow the gold light', 'Sit the way you like')
        lights(FIRST[:9], 1)
        for part, pose in POSES:
            key['poses'].append({'at': clock / FPS, 'pose': pose})
            card('Hold it there', 'Follow the light with your eyes', 2)
            lights(POSE_LIGHTS, part)
        key['poses'].append({'at': clock / FPS, 'pose': 'centre'})
        shots('Sit the way you like', 'Look at the gold ring', SHOTS[2:12], True)
    else:
        card('Test 1 of 3', 'Follow the gold light')
        lights(FIRST, 1)
        shots('Watch the person in each shot', 'Test 2 of 3', SHOTS, False)
        card('Test 3 of 3', 'Just watch the scene')
        began, down = clock, wide * HEIGHT / WIDTH
        play(SCENE[0], SCENE[1] - SCENE[0], (0, (tall - down) / 2, wide, down), 3)
        key['cuts'] += [began / FPS + cut for cut in SCENE_CUTS]
        key['parts'].append({'part': 3, 'from': began / FPS, 'to': clock / FPS})
    card('Last one', 'Follow the light again', 2.5)
    lights(LAST, 4)
    pipe.stdin.close()
    assert pipe.wait() == 0
    key['duration'] = clock / FPS
    graph, labels = [], ''
    for i, (start, seconds) in enumerate(sound):
        source_audio = f'anullsrc=r=48000:cl=stereo,atrim=0:{seconds}' if start is None else \
            f'[1:a:0]atrim={start}:{start + seconds},asetpts=PTS-STARTPTS,aresample=48000,aformat=sample_fmts=fltp:channel_layouts=stereo,afade=t=in:d=0.08,afade=t=out:st={seconds - .08}:d=0.08'
        graph.append(f'{source_audio},aformat=sample_fmts=fltp:channel_layouts=stereo,asetpts=PTS-STARTPTS[a{i}]')
        labels += f'[a{i}]'
    uses = [i for i, (start, _) in enumerate(sound) if start is not None]
    split = f'[1:a:0]asplit={len(uses)}' + ''.join(f'[s{i}]' for i in uses)
    bells = out / 'chimes.wav'
    chime_track(bells, chimes, clock / FPS)
    graph = [split] + [g.replace('[1:a:0]', f'[s{i}]') for i, g in enumerate(graph)]
    subprocess.run(['ffmpeg', '-loglevel', 'error', '-y', '-i', str(silent), '-i', str(source), '-i', str(bells), '-filter_complex',
        ';'.join(graph) + f';{labels}concat=n={len(sound)}:v=0:a=1[film];[film][2:a:0]amix=inputs=2:normalize=0:duration=first[a]', '-map', '0:v', '-map', '[a]', '-c:v', 'copy', '-c:a', 'aac', '-b:a', '192k', '-movflags', '+faststart', str(movie)], check=True)
    silent.unlink()
    bells.unlink()
    model.unlink()
    movie.with_suffix('.key.json').write_text(json.dumps(key))
    print('seconds', key['duration'], 'parts', key['parts'])
    print('faces', [round(s['x'], 2) for s in key['shots']])


if __name__ == '__main__':
    main(Path(sys.argv[1]), Path(sys.argv[2]), *sys.argv[3:4])
