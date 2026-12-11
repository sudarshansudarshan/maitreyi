# MathCheck

MathCheck reads handwritten mathematics from a camera pointed at a sheet of paper and tells you, line by line, whether the working is correct.

![How a MathCheck check works: camera, snapshot, turn upright, model, verdict](docs/mathcheck-flow.gif)

Write on paper, press **Check** (**⌘↩** on a Mac, **Ctrl+Enter** on Windows or Linux), and within a few seconds you get:

1. **A verdict banner:** green *Correct*, red *Incorrect*, orange *Partly correct*, or grey *Can't read it* / *No maths found*.
2. **What was read:** a plain-text transcription of the sheet.
3. **A step-by-step check:** every line of working marked ✓ or ✗, with a note on each.
4. **The correct answer** and a short **explanation of the first mistake**.

The sheet can lie in any direction: MathCheck turns the photo upright before checking it.

MathCheck comes in two forms:

| | Web app (`web/`) | Mac app (`MathCheck.app`) |
|---|---|---|
| Runs on | **Windows, macOS, Linux** (any modern browser) | macOS only |
| How it runs | Small Node server on `localhost:4747` plus a browser page | Native SwiftUI window |
| Model | MiniMax-M3 (cloud) | MiniMax-M3 (cloud) or Apple's on-device model |
| Camera | Any camera the browser sees; prefers Desk View | Any camera macOS sees; prefers Desk View |
| Turning upright | Apple Vision helper on a Mac; a quick model check on Windows and Linux | Apple Vision, in the app |
| Shortcuts | Check: ⌘↩ (Mac) or Ctrl+Enter (Windows/Linux) · Stop: Esc | Check: ⌘↩ · Stop: Esc |
| API key | Read by the server from `minimax_key.txt`; never sent to the browser | Built into the app's `Info.plist` at build time |

---

## How a check works

```
camera frame ─► snapshot (≤ 2400 px) ─► turn upright ─► model (teacher prompt) ─► JSON verdict ─► result
```

### 1. Camera
The page or app shows a live view from the selected camera. **Desk View** (macOS's top-down view of the desk, made from an iPhone used as a Continuity Camera) is selected automatically when it is available, and the app switches to it or away from it as the iPhone connects or disconnects. Any ordinary webcam works too, on any operating system, provided it is pointed down at the paper.

### 2. Snapshot
On **Check**, the current frame is captured and scaled to at most 2400 pixels on its long side.

### 3. Turn upright
Vision-language models struggle with sideways handwriting. In testing, a sideways sheet made the model think for minutes and misread the problem, while the same sheet upright was checked correctly in about 6 seconds. So the photo is always turned upright first. There are two ways to find the right rotation:

1. **Apple Vision (on a Mac, on-device, free).** `Orientation.swift` runs Apple's text recogniser (`VNRecognizeTextRequest`, accurate mode) on a 1400 px copy four times, telling Vision the image is rotated 0°, 90°, 180° and 270°. Each angle is scored as the sum, over recognised lines, of confidence × the number of letters, digits and maths symbols (`+ - = ( ) ^ / *`). The best angle wins, but only if it clearly beats the unrotated photo (more than 1.3 × its score and more than 4), so blank or unreadable frames are never spun around. The Mac app calls this directly. The web server calls it through a small command-line helper, `web/orient`:
   ```
   web/orient in.jpg out.jpg      # prints e.g. "90 0:3 90:41 180:2 270:5"
   ```
2. **Quick model check (Windows, Linux, or if the helper is missing).** The server sends a small copy of the photo to MiniMax with thinking off and asks one question: *which edge of the image is the top of the writing?* (top, right, bottom, left or none). The answer becomes the rotation: right → 270°, left → 90°, bottom → 180°.

In the web app, the browser sends a 1400 px copy to `POST /api/orient`, gets back the rotation in degrees, rotates the full photo itself on a canvas, and only then sends it for checking. The upright photo is the one shown under **Frame sent**, with the angle it was turned.

### 4. Model
The upright photo is sent with a fixed teacher prompt that asks the model to:
1. transcribe everything on the sheet (plain text, `^` for powers, `sqrt()` for roots);
2. check each line of working in order;
3. give a verdict (`correct`, `incorrect`, `partially_correct`, `unreadable`, `no_math`);
4. give the correct answer and explain the first mistake;
5. **never invent content**: answer `no_math` if no maths is visible, and `unreadable` if it is illegible;
6. reply with one JSON object only.

**MiniMax-M3** is called through its OpenAI-compatible Chat Completions endpoint (`https://api.minimax.io/v1/chat/completions`), with the photo as a base64 `image_url` and `reasoning_split: true`, so any reasoning comes back separately from the answer.
1. **Fast mode (default):** `thinking: {type: "disabled"}`. The model answers directly, typically in about 5 seconds.
2. **Careful mode** (web app checkbox): `thinking: {type: "adaptive"}`. The model reasons first. This is more robust on messy sheets, but can take a minute or more.

**Apple's on-device model** (Mac app only) uses the Foundation Models framework in macOS 27, which accepts an image in the prompt. It is free and works offline, but it is small: in testing it invented a problem when no sheet was in view and made basic algebra errors. Treat it as experimental.

### 5. Verdict
The reply is parsed as JSON (any `<think>…</think>` block is stripped first) and shown as the banner, transcription, step list, correct answer and explanation. A short sound plays for correct and incorrect verdicts. If the reply cannot be parsed, the raw text is shown instead.

---

## Repository layout

```
docs/mathcheck-flow.gif              The animated diagram above
web/server.js                        Local server (127.0.0.1:4747): page, /api/orient, /api/check, logging, timeouts
web/index.html                       The web page: camera, Check/Stop, careful mode, results, rotation in the browser
web/Start MathCheck Web.bat          Windows: double-click to start the server and open the page
web/Start MathCheck Web.command      macOS: double-click to start the server and open the page
MathCheck.swift                      Mac app: camera, engines, UI (SwiftUI)
Orientation.swift                    Turning upright with Apple Vision, shared by the Mac app and web/orient
orient/main.swift                    Command-line wrapper (web/orient) used by the server on a Mac
Info.plist                           Mac app metadata, camera permission text, key placeholders
build.sh                             Builds and signs MathCheck.app and web/orient (macOS)
Build and Install MathCheck.command  macOS: double-click to build, install to /Applications and open
```

## Requirements

**Web app, on Windows, macOS or Linux**
1. Node.js 18 or later (https://nodejs.org).
2. A MiniMax API key.
3. A webcam pointed at the desk, or Desk View on a Mac.
4. A recent Chrome, Edge, Firefox or Safari.

**Mac app**
1. A Mac with Apple silicon, macOS 14 or later. The Apple on-device engine needs macOS 27 with Apple Intelligence.
2. Xcode or the Command Line Tools (`xcode-select --install`).
3. A MiniMax API key, for the MiniMax engine.

## Setup

1. Put your MiniMax key in a file called `minimax_key.txt` in the repository root. It is listed in `.gitignore`, so it is never committed. You can also set the `MINIMAX_API_KEY` environment variable.
2. **Windows:** double-click `web\Start MathCheck Web.bat`, or run:
   ```
   cd web
   node server.js
   ```
   Then open http://localhost:4747.
3. **macOS:** run `./build.sh` once to build the Apple Vision helper `web/orient` (and the Mac app). Then double-click `web/Start MathCheck Web.command`, or run `cd web && node server.js`.
4. **Linux:** run `cd web && node server.js` and open http://localhost:4747.
5. **Mac app (optional):** run `./build.sh --install`, or double-click `Build and Install MathCheck.command`. The key is copied into the built app, so do not share the built app.

The server listens only on `127.0.0.1`, so other computers on your network cannot reach it. Optional environment variables: `MINIMAX_API_KEY`, `MINIMAX_MODEL` (default `MiniMax-M3`), `MINIMAX_ENDPOINT`, and `PORT` (default 4747).

## Using it

1. Put the sheet inside the dashed frame, in dark pen and good light, filling most of the frame. Any orientation is fine.
2. Press **Check** (⌘↩ on a Mac, Ctrl+Enter on Windows and Linux). While it runs, the button becomes a red **Stop** (Esc), which cancels the request.
3. Optional: type the question in the text box if it isn't written on the sheet.
4. Optional: tick **Careful (slower)** for difficult sheets, or **Auto-check every 15 s**. Pressing Stop turns auto-check off.

## Troubleshooting

1. **No camera picture.** The browser blocks the camera for pages opened in the background. Click the tab, reload, and allow the camera, or press **Enable camera**. If you denied it earlier, re-allow it in the browser's site settings for `localhost` (Safari: Settings for "localhost" › Camera; Chrome/Edge: the camera icon in the address bar). On Windows, also check Settings › Privacy & security › Camera.
2. **A check takes very long.** Careful mode is on, or the sheet is hard to read. The server window logs every check: image size, rotation, mode, MiniMax response time and verdict. Checks are cut off after 150 s.
3. **The photo is turned the wrong way.** On a Mac, make sure `web/orient` exists (run `./build.sh`). On Windows and Linux the model check can occasionally misjudge faint writing, so use darker pen or better light.
4. **"Apple's on-device model is not available: modelNotReady"** (Mac app). Apple Intelligence is still downloading its model, or the Mac and Siri languages don't match.
5. **The Mac app asks for camera permission again after each rebuild.** This is expected: the app is ad-hoc signed.

## Privacy

On a Mac, the rotation is worked out on the device. In MiniMax mode the upright photo, plus a small copy for the rotation check on Windows and Linux, is sent to MiniMax's servers. In Apple on-device mode nothing leaves the Mac. The MiniMax key is never committed to this repository and never sent to the browser.
