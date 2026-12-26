# The launch film

28 seconds, made in Blender from code. The menu and the setup window in it are pictures of the real app with made-up accounts.

One cable of light runs, reaches its limit and goes dark. The light jumps to the next Claude account, and everything comes on.

| Time | Picture | Words |
| --- | --- | --- |
| 0:00 | One coral cable, light running through it | Deep in the work. |
| 0:03 | The light goes out | Then the limit. |
| 0:06 | A spark jumps to the next coral cable. All the cables light up | Keep going. |
| 0:10 | Seven tools land on their cables | Seven tools. One menu. |
| 0:13 | The menu. The account in use runs down to 5% | See what's left. |
| 0:17 | "In use" moves to the next account | Claude switches accounts. |
| 0:19 | The setup window | Your accounts, found. |
| 0:21 | Four cables come together and make the icon | Claw Router. All your AI subscriptions, working together. |

The score is at 120 beats a minute, so a cut or a change falls on every half second. Its two-second silence is at 0:04, when the light is out.

## Make it

You need Blender 5.3, ffmpeg and [uv](https://docs.astral.sh/uv/). On an M4 Max the frames take about 2 to 3 seconds each.

```sh
uv venv && uv pip install numpy scipy opencv-python-headless pillow OpenEXR
.venv/bin/python sound_mix.py score.mp3 mix.wav
./final.sh . cache/wide 1920 1080 56
.venv/bin/python post.py cache/wide -o wide.mp4 -a mix.wav
./final.sh . cache/phone 1080 1920 56
.venv/bin/python post.py cache/phone -o phone.mp4 -a mix.wav
```

`still.sh menu 430` draws one frame of one shot, which is the quick way to try a change.

| File | What it does |
| --- | --- |
| `shots.py` | The six shots: what is in them, and where the camera goes |
| `film.py` | Cables, light, materials and the renderer |
| `post.py` | Glow, color, grain and the words on screen |
| `sound_mix.py` | Cuts the score and adds the sounds |
| `cap.sh` | Takes the pictures of the app in `ui/` |
| `logo.swift` | Draws the tool logos in `ui/` |

The typeface is Inter Display, under the license in `fonts/`.
