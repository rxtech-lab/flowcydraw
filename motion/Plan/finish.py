"""Prepare readable English captions, chapter stops and a fast-start MP4 without re-encoding."""
import json
import re
import subprocess
import sys
import wave
from pathlib import Path

import numpy as np


def clock(ms):
    return f'{ms // 3600000:02}:{ms // 60000 % 60:02}:{ms // 1000 % 60:02},{ms % 1000:03}'


def offset(clock):
    h, m, s, ms = map(int, re.split('[:,]', clock))
    return ((h * 60 + m) * 60 + s) * 1000 + ms


def halves(words, wrap):
    options = []
    for i in range(1, len(words)):
        left = ' '.join(words[:i])
        right = ' '.join(words[i:])
        cost = abs(len(left) - len(right))
        if wrap and max(len(left), len(right)) > 42:
            cost += 150
        if left[-1] in ',.?!':
            cost -= 14 if wrap else 30
        if words[i].lower() in ['and', 'or', 'when', 'while', 'then', 'with', 'to', 'before', 'without']:
            cost -= 8
        if words[i - 1].lower() in ['a', 'an', 'the', 'of', 'for', 'you', 'to', 'and', 'your']:
            cost += 15
        options.append((cost, left, right))
    return min(options)[1:]


def captions(scenes):
    with wave.open('public/Voice.wav') as w:
        assert w.getframerate() == 24000 and w.getnchannels() == 1
        samples = np.frombuffer(w.readframes(w.getnframes()), '<i2').astype(float)
    envelope = np.mean(np.abs(samples.reshape(-1, 24)), axis=1)
    envelope = np.convolve(envelope, np.ones(65) / 65, 'same')
    cues = []

    def emit(a, b, line):
        if len(line) > 78 or b - a > 6000:
            left, right = halves(line.split(), False)
            guess = a + int((b - a) * len(left) / len(line))
            search = np.arange(max(a + 1020, guess - 520), min(b - 1020, guess + 520))
            # Choose a nearby low-energy boundary in the original recording.
            cut = int(search[np.argmin(envelope[search] + .003 * (search - guess) ** 2)])
            emit(a, cut, left)
            emit(cut, b, right)
            return
        if len(line) > 42:
            line = '\n'.join(halves(line.split(), True))
        cues.append(f'{len(cues) + 1}\n{clock(a)} --> {clock(b)}\n{line}\n')

    raw = Path('FlowcyDraw.srt').read_text().strip().split('\n\n')
    for block in raw:
        _, times, *lines = block.splitlines()
        start, end = map(offset, times.split(' --> '))
        emit(start, end, ' '.join(lines))
    assert len(raw) >= sum(len(scene['beats']) for scene in scenes)
    Path('FlowcyDraw.srt').write_text('\n'.join(cues))
    print(len(cues), 'caption cues')


def main():
    scenes = json.loads(Path('src/timing.ts').read_text().split('=', 1)[1].strip(' ;\n'))
    captions(scenes)
    chapters = [';FFMETADATA1', 'title=First Visit | FlowcyDraw implementation plan v5']
    for sc in scenes:
        chapters.extend(['[CHAPTER]', 'TIMEBASE=1/1000', f"START={round(1000*sc['start'])}",
                         f"END={round(1000*sc['end'])}", f"title={sc['title']}"])
    Path('chapters.ffmeta').write_text('\n'.join(chapters) + '\n')
    if len(sys.argv) == 1:
        return
    master = sys.argv[1]
    mix = sys.argv[2] if len(sys.argv) > 2 else master
    subprocess.run(['ffmpeg', '-v', 'error', '-y', '-i', master, '-i', mix, '-i', 'FlowcyDraw.srt',
                    '-f', 'ffmetadata', '-i', 'chapters.ffmeta', '-map', '0:v:0', '-map', '1:a:0',
                    '-map', '2:s:0', '-map_metadata', '3', '-map_chapters', '3', '-c', 'copy',
                    '-c:s', 'mov_text', '-metadata:s:a:0', 'language=eng', '-metadata:s:s:0',
                    'language=eng', '-disposition:s:0', '0', '-movflags', '+faststart',
                    '-t', str(scenes[-1]['end']), 'FlowcyDraw.mp4'], check=True)


if __name__ == '__main__':
    main()
