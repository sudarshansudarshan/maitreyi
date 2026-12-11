// MathCheck web — local server. Serves the page and relays checks to MiniMax.
// Start: node server.js   (then open http://localhost:4747)
// Key: ../minimax_key.txt (or MINIMAX_API_KEY env var). Bound to 127.0.0.1 only.

const http = require("http");
const fs = require("fs");
const path = require("path");
const os = require("os");
const { execFile } = require("child_process");

// Turn the photo upright with the on-device helper (web/orient, built by build.sh).
async function upright(b64) {
  const bin = path.join(__dirname, "orient");
  if (!fs.existsSync(bin)) return { image: b64, degrees: 0, note: "orientation helper not built" };
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "mathcheck-"));
  const inPath = path.join(dir, "in.jpg"), outPath = path.join(dir, "out.jpg");
  try {
    fs.writeFileSync(inPath, Buffer.from(b64, "base64"));
    const out = await new Promise((resolve, reject) =>
      execFile(bin, [inPath, outPath], { timeout: 20000 }, (e, stdout) => e ? reject(e) : resolve(stdout)));
    const [deg, ...scores] = out.trim().split(" ");
    return { image: fs.readFileSync(outPath).toString("base64"), degrees: Number(deg) || 0, scores: scores.join(" ") };
  } catch (e) {
    return { image: b64, degrees: 0, note: e.message };
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

const PORT = Number(process.env.PORT || 4747);
const ENDPOINT = process.env.MINIMAX_ENDPOINT || "https://api.minimax.io/v1/chat/completions";
const MODEL = process.env.MINIMAX_MODEL || "MiniMax-M3";

function readKey() {
  if (process.env.MINIMAX_API_KEY) return process.env.MINIMAX_API_KEY.trim();
  for (const p of [path.join(__dirname, "minimax_key.txt"), path.join(__dirname, "..", "minimax_key.txt")]) {
    try { return fs.readFileSync(p, "utf8").trim(); } catch {}
  }
  return "";
}

const SYSTEM_PROMPT = `You are a careful mathematics teacher. You are shown a camera photo of a sheet of paper with handwritten mathematics.
The sheet may be rotated (even sideways or upside down) or seen at an angle: read it in its natural orientation.
Never invent content. If you cannot see handwritten maths, use the verdict "no_math"; if you cannot read it reliably, use "unreadable".
1. Read everything written on the sheet: the problem and every line of working. Transcribe it as plain text (use ^ for powers, / for fractions, sqrt() for roots).
2. Check each line of working for mathematical correctness, in order. A line is wrong if it does not follow from the previous line or contains an arithmetic or algebraic error.
3. Decide an overall verdict: "correct" (final answer and working right), "incorrect" (final answer wrong), "partially_correct" (answer right but a step is wrong, or work unfinished), "unreadable", or "no_math".
4. Give the correct final answer and a short explanation of the first mistake, if any.
Reply with ONLY one JSON object, no other text, in exactly this shape:
{"transcription": "...", "verdict": "correct|incorrect|partially_correct|unreadable|no_math", "steps": [{"line": "...", "ok": true, "note": "..."}], "correct_answer": "...", "explanation": "..."}`;

function extractJSON(text) {
  let t = (text || "").replace(/<think>[\s\S]*?<\/think>/g, "");
  const a = t.indexOf("{"), b = t.lastIndexOf("}");
  if (a < 0 || b <= a) return null;
  try { return JSON.parse(t.slice(a, b + 1)); } catch { return null; }
}

function log(msg) { console.log(`[${new Date().toLocaleTimeString()}] ${msg}`); }

function send(res, code, obj) {
  res.writeHead(code, { "Content-Type": "application/json" });
  res.end(JSON.stringify(obj));
}

async function check(req, res) {
  let body = "";
  for await (const chunk of req) {
    body += chunk;
    if (body.length > 25e6) return send(res, 413, { error: "Image too large." });
  }
  let input;
  try { input = JSON.parse(body); } catch { return send(res, 400, { error: "Bad request." }); }
  const key = readKey();
  if (!key) return send(res, 500, { error: "No MiniMax key. Put it in minimax_key.txt next to the web folder." });

  const q = (input.question || "").trim();
  const userText = q ? `The problem being solved is: ${q}\nCheck the handwritten working in this photo.` : "Check the handwritten maths in this photo.";

  // Cancel the MiniMax call if the browser presses Stop (closes the request), or after 150 s.
  const ac = new AbortController();
  let timedOut = false;
  const timer = setTimeout(() => { timedOut = true; ac.abort(); }, 150000);
  res.on("close", () => { clearTimeout(timer); if (!res.writableEnded) { log("browser stopped the check"); ac.abort(); } });

  const started = Date.now();
  log(`check received: image ${(input.image || "").length * 3 / 4 / 1024 | 0} KB ${input.size || ""}, ${input.careful ? "careful (thinking on)" : "fast (thinking off)"}`);
  const t0 = Date.now();
  const up = await upright(input.image || "");
  log(`upright: turned ${up.degrees}° in ${((Date.now() - t0) / 1000).toFixed(1)} s ${up.scores ? "(scores " + up.scores + ")" : "(" + up.note + ")"}; sending to ${MODEL}…`);
  try {
    const r = await fetch(ENDPOINT, {
      method: "POST",
      signal: ac.signal,
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${key}` },
      body: JSON.stringify({
        model: MODEL,
        temperature: 0.1,
        max_tokens: 32000,
        thinking: { type: input.careful ? "adaptive" : "disabled" },
        reasoning_split: true,
        messages: [
          { role: "system", content: SYSTEM_PROMPT },
          { role: "user", content: [
            { type: "text", text: userText },
            { type: "image_url", image_url: { url: `data:image/jpeg;base64,${up.image}` } },
          ] },
        ],
      }),
    });
    const text = await r.text();
    log(`MiniMax replied: HTTP ${r.status} after ${((Date.now() - started) / 1000).toFixed(1)} s`);
    if (!r.ok) return send(res, 502, { error: `MiniMax HTTP ${r.status}: ${text.slice(0, 400)}` });
    const obj = JSON.parse(text);
    if (obj.base_resp && obj.base_resp.status_code) {
      return send(res, 502, { error: `MiniMax error ${obj.base_resp.status_code}: ${obj.base_resp.status_msg || ""}` });
    }
    const msg = obj.choices && obj.choices[0] && obj.choices[0].message;
    const content = msg ? (typeof msg.content === "string" ? msg.content : (msg.content || []).map(p => p.text || "").join("")) : "";
    const result = extractJSON(content);
    log(`verdict: ${result ? result.verdict : "could not parse reply"}`);
    send(res, 200, { result, raw: content, seconds: (Date.now() - started) / 1000, model: MODEL,
                     degrees: up.degrees, upright: up.degrees ? `data:image/jpeg;base64,${up.image}` : null });
  } catch (e) {
    if (timedOut) { log("MiniMax took over 150 s; gave up"); return send(res, 504, { error: "MiniMax took over 150 seconds and was stopped. Try again, with the sheet upright and well lit." }); }
    if (ac.signal.aborted) return; // stopped by the user
    log(`error: ${e.message}`);
    send(res, 502, { error: `Could not reach MiniMax: ${e.message}` });
  } finally { clearTimeout(timer); }
}

const server = http.createServer((req, res) => {
  if (req.method === "POST" && req.url === "/api/check") return void check(req, res);
  if (req.method === "GET" && (req.url === "/" || req.url === "/index.html")) {
    res.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
    return void fs.createReadStream(path.join(__dirname, "index.html")).pipe(res);
  }
  res.writeHead(404); res.end("Not found");
});

server.listen(PORT, "127.0.0.1", () => {
  console.log(`MathCheck web is running at http://localhost:${PORT}`);
  console.log(readKey() ? "MiniMax key found." : "WARNING: no MiniMax key found.");
  console.log("Keep this window open. Close it (or press Ctrl+C) to stop the server.");
});
