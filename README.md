# MathCheck

MathCheck is a small web app that reads handwritten mathematics from a camera pointed at a sheet of paper and tells you, line by line, whether the working is correct. It runs on your own computer (Windows, macOS or Linux) and opens in the browser.

Write on paper and press **Check** (**Ctrl+Enter** on Windows and Linux, **⌘↩** on macOS) to get:

1. **A verdict banner:** green *Correct*, red *Incorrect*, orange *Partly correct*, or grey *Can't read it* / *No maths found*.
2. **What was read:** a plain-text transcription of the sheet.
3. **A step-by-step check:** every line of working marked ✓ or ✗, with a note on each.
4. **The correct answer** and a short **explanation of the first mistake**.

The sheet can lie in any direction: MathCheck turns the photo upright before checking it.

---

## How a check works

```
camera ─► snapshot (≤ 2400 px) ─► turn upright ─► vision model ─► JSON verdict ─► result
```

The app has two parts: a small Node server (`server.js`) on `localhost:4747` and a web page (`index.html`). The page handles the camera and the display. The server holds the API key and talks to the model, so the key never reaches the browser.

### 1. Camera
The page shows a live view from the selected camera, using the browser's `getUserMedia`. Any webcam works on any operating system, provided it is pointed down at the paper. On a Mac with an iPhone nearby, **Desk View** (a top-down view of the desk made by Continuity Camera) is selected automatically when it appears.

### 2. Snapshot
On **Check**, the current frame is drawn onto a canvas and scaled to at most 2400 pixels on its long side.

### 3. Turn upright
MathCheck turns each photo upright to help the model read the handwriting:

1. The page sends a 1400 px copy to `POST /api/orient`.
2. The server works out the clockwise rotation (0°, 90°, 180° or 270°) that makes the writing upright, in one of two ways:
   1. **Quick model check (all platforms).** The server asks the selected model, with reasoning off, which edge of the image is the top of the writing (top, right, bottom, left or none). The answer becomes the rotation: right → 270°, left → 90°, bottom → 180°.
   2. **On-device helper (optional, macOS).** If `orient/orient` has been built, the server uses it instead. The helper is free, needs no network and doesn't use the API. It runs Apple's Vision text recogniser at all four angles and scores each one as the sum, over recognised lines, of confidence × the number of letters, digits and maths symbols. The best angle wins only if it clearly beats the unrotated photo (more than 1.3 × its score and more than 4), so blank or unreadable frames are never spun around.
3. The page rotates the full photo on a canvas, and the upright version is the one checked and shown under **Frame sent**, with the angle it was turned.

### 4. Model
MathCheck uses **MiniMax-M3** whenever it finds a MiniMax key. When the MiniMax key is missing or blank, it uses **NVIDIA Nemotron 3.5 Super VL** through OpenRouter if an OpenRouter key is available. This selection applies to worksheet checks and model-based orientation.

`POST /api/check` sends the upright photo to the selected provider's Chat Completions endpoint. The request includes the photo as a base64 `image_url` and a fixed teacher prompt that asks the model to:
1. transcribe everything on the sheet (plain text, `^` for powers, `sqrt()` for roots);
2. check each line of working in order;
3. give a verdict (`correct`, `incorrect`, `partially_correct`, `unreadable`, `no_math`);
4. give the correct answer and explain the first mistake;
5. **never invent content**: answer `no_math` if no maths is visible, and `unreadable` if it is illegible;
6. reply with one JSON object only.

**Fast** mode disables thinking on MiniMax and reasoning on OpenRouter. The **Careful** checkbox uses MiniMax's adaptive thinking or enables OpenRouter reasoning to give the model time to work through harder sheets.

### 5. Verdict
The server parses the reply as JSON (dropping any `<think>…</think>` block) and the page shows the banner, transcription, step list, correct answer and explanation. A short tone plays for correct and incorrect verdicts. If the reply can't be parsed, the raw text is shown instead.

The server logs the image size, rotation and how it was found, mode, provider response time and verdict. A check is cut off after 150 seconds, and pressing **Stop** cancels the server's request to the selected provider.

---

## Files

```
server.js                      Local server (127.0.0.1:4747): serves the page, /api/orient, /api/check, logging, timeouts
index.html                     The page: camera, Check/Stop, careful mode, auto-check, rotation on a canvas, results
Start MathCheck Web.bat        Windows: double-click to start the server and open the page
Start MathCheck Web.command    macOS: double-click to start (builds the optional helper the first time)
minimax_key.txt                Local MiniMax API key (ignored by Git)
openrouter_key.txt             Local OpenRouter API key (ignored by Git)
.runtime/node/                 Local Node.js runtime (ignored by Git)
orient/                        Optional macOS on-device orientation helper (Apple Vision)
  Orientation.swift            Scores the four angles and rotates the photo
  main.swift                   Command line: orient/orient in.jpg out.jpg  →  prints "<degrees> <scores>"
  build.sh                     Builds orient/orient (needs Xcode Command Line Tools)
```

The server uses Node's built-in modules. Start it directly with the Node binary in `.runtime/node/`.

## Requirements

1. A project-local Node.js runtime (Node.js 18 or later).
2. A MiniMax or OpenRouter API key.
3. A webcam pointed at the desk.
4. A recent Chrome, Edge, Firefox or Safari.

## Setup

1. Put each API key on its own in the corresponding file next to `server.js`. Create the files as needed. Git ignores both.
   - **MiniMax (primary)** uses `MINIMAX_API_KEY`, then the project’s `minimax_key.txt`, then `minimax_key.txt` in the parent folder.
   - **OpenRouter (fallback)** uses the project’s `openrouter_key.txt`, then `OPENROUTER_API_KEY`. [NVIDIA Nemotron 3.5 Super VL on OpenRouter](https://openrouter.ai/nvidia/nemotron-3.5-super-vl)
2. If `.runtime/node/` is missing, get the Node.js binary for your OS and architecture. On macOS and Linux, extract the binary archive and place its `bin/node` at `.runtime/node/bin/node`. On Windows, place the standalone `node.exe` at `.runtime/node/node.exe`. [Node.js downloads](https://nodejs.org/en/blog/release/v24.24.0)
3. Start the server.
   1. **Windows** — double-click `Start MathCheck Web.bat`.
   2. **macOS** — double-click `Start MathCheck Web.command`.
   3. **macOS or Linux terminal** — run `./.runtime/node/bin/node server.js` from this folder.
4. Open [http://localhost:4747](http://localhost:4747) if it didn't open by itself, and allow camera access.

The server listens only on `127.0.0.1`, so other computers on your network can't reach it. Keep its window open while you use the app, and close the window to stop it. Set `PORT` to use a port other than `4747`. `MINIMAX_MODEL` and `MINIMAX_ENDPOINT` override the MiniMax defaults. `OPENROUTER_MODEL` overrides the OpenRouter model, which defaults to `nvidia/nemotron-3.5-super-vl`.

## Using it

1. Put the sheet inside the dashed frame, in dark pen and good light, filling most of the frame. Any orientation is fine.
2. Press **Check** (Ctrl+Enter or ⌘↩). While it runs, the button becomes a red **Stop** (Esc), which cancels the request.
3. Optional: type the question in the text box if it isn't written on the sheet.
4. Optional: pick a camera from the **Camera** menu, tick **Careful (slower)** for hard sheets, or turn on **Auto-check every 15 s**. Pressing Stop turns auto-check off.

## Troubleshooting

1. **No camera picture.** Browsers block the camera for pages opened in the background. Click the tab, reload, and allow the camera, or press **Enable camera**. If you denied it earlier, re-allow it in the browser's site settings for `localhost` (Chrome/Edge: the camera icon in the address bar; Safari: Settings for "localhost" › Camera). On Windows, also check Settings › Privacy & security › Camera.
2. **A check takes very long.** Careful mode is on, or the sheet is hard to read. Check the server window's log, and use fast mode, darker pen or better light.
3. **The photo is turned the wrong way.** The quick model check can misjudge faint writing, so use darker pen or better light. On macOS, building the on-device helper (`orient/build.sh`) is more reliable.
4. **"No API key found."** Paste a key into `minimax_key.txt` or `openrouter_key.txt` next to `server.js` and save it.

## Privacy

The server sends the upright photo to the selected provider for checking. When the app uses model-based orientation, it also sends a smaller copy. The on-device helper uses temporary photo files and removes them after each check. The local server uses the selected provider’s API key for authentication and returns the model's reply to the browser.
