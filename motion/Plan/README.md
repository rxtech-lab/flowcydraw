# First Visit — FlowcyDraw v5

[Watch the film](FlowcyDraw.mp4) · [English captions](FlowcyDraw.srt) · [Narration script](script.txt) · [Frame gallery](Preview.jpg)

A 7 minute 44 second walkthrough of the proposed drawing app in *Implementation Plan - v5.md*. The illustrated interfaces and device interactions show intended behavior. The four frames in chapter 24 come from the plan's proposed 30-second welcome film.

| Start | Section | Question |
| --- | --- | --- |
| 00:00 | The canvas | What happens to a connector when its box moves? |
| 01:33 | The agent | Can an assistant return editable shapes? |
| 02:42 | The file | What survives a save and a round trip? |
| 03:34 | The room | How do approvals, concurrent edits and recovery work? |
| 05:47 | The release | What must the team prove before shipping? |
| 07:23 | Back to the arrow | Can the next editor still change the diagram? |

The movie contains 26 chapter stops and an optional English subtitle track. The SRT contains the same captions for players that use separate files.

## Editing

Install Git LFS and run `git lfs pull` from the repository root to download the video and audio files before opening the project.

Open `FlowcyDraw.rxfilmstudio` in Film Studio. The sequence is **First Visit • FlowcyDraw v5**. V1 holds the MotionSwift picture, A1 the English narration and A2 the instrumental score. The package has its own copies of the media. The 26 picture and voice cuts fall within one frame of the chapter markers, during the pauses between scenes. The music runs continuously. Captions and chapters are added at packaging time. Changes to the Film Studio timeline may require corresponding retiming of the SRT and chapters.

Edit the artwork, motion and shot logic in `src/index.tsx`. The composition runs at 24 fps. Each entry in `src/timing.ts` gives the absolute start and end in seconds and local offsets for the spoken lines. The chapter titles and spoken lines are grouped by blank lines in `script.txt`.

## Rebuild on a Mac

Use the MotionSwift CLI, FFmpeg and Python with NumPy. The included sound files are ready to use. The typesetting uses Avenir Next and Chalkboard SE.

```sh
# Run from motion/Plan with a disposable directory in S.
M="$HOME/Desktop/rxlab/MotionSwift/.build/release/motionswift"
"$M" check --project . --entry src/index.tsx
"$M" render --project . --entry src/index.tsx FirstVisit "$S/Master.mp4" \
  --codec=h264 --encoder=videotoolbox --quality=90 --concurrency=5
```

For the delivered cut, Film Studio MCP exported the two audio tracks as an AAC mix. To rebuild with this workflow, export the audio from that sequence as `$S/Mix.m4a` and run the command below. Omit the final argument to use the MotionSwift mix instead. This rewrites the MP4, SRT and chapter metadata. The video stream is copied without recompression.

```sh
python3 finish.py "$S/Master.mp4" "$S/Mix.m4a"
```

## Sound

- `public/Voice.wav` is local English speech synthesized using Kokoro ONNX, voice `af_heart`, speed 0.97. To regenerate it, install kokoro-onnx 0.6.1 and NumPy, export `S` pointing at a working directory containing the Kokoro v1 model as `kokoro.onnx` and its matching `voices.bin`, then run `python3 voice.py`. The model files are separate. This also rebuilds the line timings and captions. Keep the shot order and cue counts aligned with the animation code.
- `public/Score.wav` is an original stereo instrumental. Run `python3 score.py` with NumPy and SciPy after a voice change to fit the music and its level changes to the new track.
- The two WAV files are also used by the MotionSwift composition. Reimport updated renders or stems in Film Studio to replace the copies in the package.
