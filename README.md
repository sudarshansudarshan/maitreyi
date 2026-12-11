# MathCheck

MathCheck reads handwritten mathematics from a camera pointed at a sheet of paper and tells you, line by line, whether the working is correct.

Write on paper, press **⌘↩**, and within a few seconds you get:

1. **A verdict banner:** green *Correct*, red *Incorrect*, orange *Partly correct*, or grey *Can't read it* / *No maths found*.
2. **What was read:** a plain-text transcription of the sheet.
3. **A step-by-step check:** every line of working marked ✓ or ✗, with a note on each.
4. **The correct answer** and a short **explanation of the first mistake**.

It comes in two forms that share the same prompt and the same orientation step:

| | Mac app (`MathCheck.app`) | Web app (`web/`, runs on `localhost`) |
|---|---|---|
| UI | Native SwiftUI window | Browser page served by a small Node server |
| Engines | MiniMax-M3 (cloud) or Apple's on-device model | MiniMax-M3 (cloud) |
| Camera | Any camera macOS sees; prefers Desk View | Any camera the browser sees; prefers Desk View |
| Auto-upright | Yes (in-process) | Yes (via the `orient` helper) |
| Where the API key lives | Baked into the app's `Info.plist` at build time | Read by the server from `minimax_key.txt`; never sent to the browser |

---

## How a check works

```
camera frame ──► snapshot (≤2400 px JPEG)
             ──► turn upright (Apple Vision text recognition at 0°/90°/180°/270°)
             ──► vision-language model (MiniMax-M3 or Apple on-device)
             ──► JSON verdict ──► rendered result
```

### 1. Capture
The app grabs the latest frame from the selected camera and scales it to at most 2400 pixels on the long side.

**Desk View** (macOS's top-down view of the desk from an iPhone used as a Continuity Camera) is picked automatically when it is available. If the iPhone connects or disconnects while the app is open, it switches cameras on its own. Any ordinary USB webcam also works if it is pointed down at the sheet.

### 2. Turn the photo upright (`Orientation.swift`)
Reading-models struggle badly with sideways handwriting: in testing, a sideways sheet made MiniMax think for minutes and misread the problem, while the same sheet upright was checked correctly in about 6 seconds. So before any model sees the photo, MathCheck rotates it upright:

1. The photo is scaled down to 1400 px and Apple's Vision text recogniser (`VNRecognizeTextRequest`, accurate mode, on-device) reads it four times, telling Vision the image is rotated 0°, 90°, 180° and 270°.
2. Each angle gets a score: for every recognised line, the recogniser's confidence × the number of letters, digits and maths symbols (`+ - = ( ) ^ / *`).
3. The highest-scoring angle wins, but the photo is only rotated if that angle beats the unrotated photo clearly (score > 1.3 × the upright score and > 4). This prevents spurious rotations of blank or unreadable frames.
4. The full-resolution photo is rotated with Core Image and re-encoded as JPEG.

The Mac app calls `Uprighter.upright()` directly. The web server calls the same code through a tiny command-line helper, `web/orient` (built from `orient/main.swift` + `Orientation.swift`):

```
web/orient in.jpg out.jpg
# prints: <degrees turned> <score per angle>, e.g.  "90 0:3 90:41 180:2 270:5"
```

If the helper is missing, the web server sends the photo as it is.

### 3. Ask the model
The upright photo is sent with a fixed teacher prompt that asks the model to:
1. transcribe everything on the sheet (plain text, `^` for powers, `sqrt()` for roots);
2. check each line of working in order;
3. give a verdict (`correct`, `incorrect`, `partially_correct`, `unreadable`, `no_math`);
4. give the correct answer and explain the first mistake;
5. **never invent content**: if no maths is visible, answer `no_math`, and if it is illegible, `unreadable`;
6. reply with one JSON object only.

**MiniMax-M3** is called through its OpenAI-compatible Chat Completions endpoint (`https://api.minimax.io/v1/chat/completions`) with the image as a base64 `image_url`, `reasoning_split: true` (so the model's thinking comes back separately from the answer), and:
- **Fast mode (default):** `thinking: {type: "disabled"}`. The model answers directly, typically in about 5 seconds.
- **Careful mode** (web app checkbox): `thinking: {type: "adaptive"}`. The model reasons first. This is more robust on messy sheets but can take a minute or more.

**Apple's on-device model** (Mac app only) uses the Foundation Models framework in macOS 27, which accepts an image in the prompt. It is free and offline, but small. In testing it invented a problem when no sheet was in view and made basic algebra errors, so treat it as experimental. It needs Apple Intelligence to be available and its model downloaded, which requires the Mac's language and Siri's language to match.

### 4. Show the result
The reply is parsed as JSON (any `<think>…</think>` block is stripped first) and rendered. A short sound plays for correct and incorrect verdicts. If the reply can't be parsed, the raw text is shown instead. The photo actually sent (after rotation) is shown under **Frame sent**, together with the time taken and, when applicable, the angle the photo was turned.

---

## Repository layout

```
MathCheck.swift                      Mac app: camera, engines, UI (SwiftUI)
Orientation.swift                    Auto-upright (Apple Vision), shared by app and helper
orient/main.swift                    Command-line wrapper around Orientation.swift for the web server
Info.plist                           App bundle metadata, camera permission text, key placeholders
build.sh                             Builds and signs MathCheck.app and web/orient
Build and Install MathCheck.command  Double-click: build, install to /Applications, open
web/server.js                        Local Node server (127.0.0.1:4747): serves the page, uprights the photo, calls MiniMax
web/index.html                       The web page: camera, Check/Stop, results
web/Start MathCheck Web.command      Double-click: start the server and open the page
```

## Requirements

1. A Mac with Apple silicon running macOS 14 or later. The Apple on-device engine needs macOS 27 with Apple Intelligence.
2. Xcode or the Command Line Tools (`xcode-select --install`) for `swiftc`.
3. Node.js 18 or later for the web app.
4. A MiniMax API key for the MiniMax engine.
5. Optional: an iPhone near the Mac for Desk View, or any webcam pointed at the desk.

## Setup

1. Put your MiniMax key in a file called `minimax_key.txt` in the repository root. It is listed in `.gitignore`, so it is never committed.
2. Build and install the Mac app (this also builds the `web/orient` helper):
   ```
   ./build.sh --install        # or double-click "Build and Install MathCheck.command"
   ```
   The key is copied into the built app's `Info.plist`, so do not share the built app.
3. Start the web app:
   ```
   cd web && node server.js    # or double-click "Start MathCheck Web.command"
   ```
   Then open http://localhost:4747. The server listens only on `127.0.0.1`, so other computers can't reach it.

Optional environment variables for `build.sh` and `server.js`: `MINIMAX_API_KEY`, `MINIMAX_MODEL` (default `MiniMax-M3`), `MINIMAX_ENDPOINT`, and `PORT` (web, default 4747).

## Using it

1. Put the sheet inside the dashed frame, in dark pen and good light, filling most of the frame. Upright is best, but MathCheck will turn it if needed.
2. Press **Check** (⌘↩). While a check runs, the button becomes a red **Stop** (Esc), which cancels the request.
3. Optional: type the question in the text box if it isn't written on the sheet.
4. Optional: turn on **Auto-check every 15 s**. Pressing Stop turns it off.

## Troubleshooting

1. **The web page shows no camera.** Safari blocks the camera for pages opened in the background. Click the tab, reload (⌘R) and allow the camera, or use **Enable camera**. If it was denied before, go to Safari › Settings for "localhost" › Camera › Allow.
2. **"Apple's on-device model is not available: modelNotReady."** Apple Intelligence is still downloading its model, or the Mac and Siri languages don't match. In System Settings › Siri, "Siri is updating" means the download is in progress.
3. **A check takes very long.** You are probably in Careful mode or the sheet is hard to read. Use fast mode, or improve light, pen and framing. The web server's Terminal window logs each check: image size, rotation, mode, MiniMax response time and verdict. Checks are cut off after 150 s.
4. **Camera permission is asked again after each rebuild.** This is expected: the app is ad-hoc signed, so macOS treats every build as a new app.

## Privacy

Photos are processed on the Mac for orientation. In MiniMax mode the upright photo is sent to MiniMax's servers. In Apple on-device mode nothing leaves the Mac. The MiniMax key is never committed to this repository and never sent to the browser.
