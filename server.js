// MathCheck web — local server (macOS, Windows, Linux).
// Serves the page, finds which way the sheet faces, and relays checks to MiniMax or OpenRouter.
//
// Start with the project-local Node.js runtime, then open http://localhost:4747.
// Keys: minimax_key.txt for MiniMax and openrouter_key.txt for the OpenRouter fallback.
// Listens on 127.0.0.1 only, so other computers cannot reach it.

const http = require("http");
const fs = require("fs");
const path = require("path");
const os = require("os");
const { execFile } = require("child_process");

const PORT = Number(process.env.PORT || 4747);
const MINIMAX_ENDPOINT = process.env.MINIMAX_ENDPOINT || "https://api.minimax.io/v1/chat/completions";
const MINIMAX_MODEL = process.env.MINIMAX_MODEL || "MiniMax-M3";
const OPENROUTER_ENDPOINT = "https://openrouter.ai/api/v1/chat/completions";
const OPENROUTER_MODEL = process.env.OPENROUTER_MODEL || "nvidia/nemotron-3.5-super-vl";
const ORIENT_BIN = path.join(__dirname, "orient", "orient"); // optional macOS helper, built by orient/build.sh
const MISSING_KEY = "No API key found. Paste a MiniMax key into minimax_key.txt or an OpenRouter key into openrouter_key.txt next to server.js.";

function log(msg) { console.log(`[${new Date().toLocaleTimeString()}] ${msg}`); }

function readKeyFile(file) {
  try {
    return fs.readFileSync(file, "utf8").trim();
  } catch {
    return "";
  }
}

function selectProvider() {
  const miniMaxKey = process.env.MINIMAX_API_KEY?.trim() ||
    readKeyFile(path.join(__dirname, "minimax_key.txt")) ||
    readKeyFile(path.join(__dirname, "..", "minimax_key.txt"));
  if (miniMaxKey) {
    return { name: "MiniMax", model: MINIMAX_MODEL, key: miniMaxKey, complete: callMiniMax };
  }

  const openRouterKey = readKeyFile(path.join(__dirname, "openrouter_key.txt")) ||
    process.env.OPENROUTER_API_KEY?.trim();
  if (openRouterKey) {
    return { name: "OpenRouter", model: OPENROUTER_MODEL, key: openRouterKey, complete: callOpenRouter };
  }
  return null;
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

const ORIENT_PROMPT = `Look at the handwriting on the paper in this photo. Which edge of the IMAGE is the top of the writing
(the side the letters' tops point to)? Answer with exactly one word: top, right, bottom, left, or none (if there is no writing).`;

function extractJSON(text) {
  const t = (text || "").replace(/<think>[\s\S]*?<\/think>/g, "");
  const a = t.indexOf("{"), b = t.lastIndexOf("}");
  if (a < 0 || b <= a) return null;
  try { return JSON.parse(t.slice(a, b + 1)); } catch { return null; }
}

function send(res, code, obj) {
  if (res.writableEnded || res.destroyed) return;
  res.writeHead(code, { "Content-Type": "application/json" });
  res.end(JSON.stringify(obj));
}

async function readJSON(req) {
  let body = "";
  for await (const chunk of req) {
    body += chunk;
    if (body.length > 25e6) throw Object.assign(new Error("Image too large."), { code: 413 });
  }
  return JSON.parse(body);
}

// Abort the upstream call when the browser presses Stop (closes the request) or after `ms`.
function guard(res, ms) {
  const ac = new AbortController();
  const g = { signal: ac.signal, timedOut: false };
  const timer = setTimeout(() => { g.timedOut = true; ac.abort(); }, ms);
  res.on("close", () => { clearTimeout(timer); if (!res.writableEnded) ac.abort(); });
  g.done = () => clearTimeout(timer);
  return g;
}

async function callMiniMax(key, messages, { thinking = false, maxTokens = 32000, signal }) {
  const r = await fetch(MINIMAX_ENDPOINT, {
    method: "POST",
    signal,
    headers: { "Content-Type": "application/json", Authorization: `Bearer ${key}` },
    body: JSON.stringify({
      model: MINIMAX_MODEL, temperature: 0.1, max_tokens: maxTokens,
      thinking: { type: thinking ? "adaptive" : "disabled" },
      reasoning_split: true,
      messages,
    }),
  });
  const text = await r.text();
  if (!r.ok) throw new Error(`MiniMax HTTP ${r.status}: ${text.slice(0, 400)}`);
  const obj = JSON.parse(text);
  if (obj.base_resp && obj.base_resp.status_code) {
    throw new Error(`MiniMax error ${obj.base_resp.status_code}: ${obj.base_resp.status_msg || ""}`);
  }
  const msg = obj.choices && obj.choices[0] && obj.choices[0].message;
  if (!msg) return "";
  return typeof msg.content === "string" ? msg.content : (msg.content || []).map(p => p.text || "").join("");
}

async function callOpenRouter(key, messages, { thinking = false, maxTokens = 32000, signal }) {
  const response = await fetch(OPENROUTER_ENDPOINT, {
    method: "POST",
    signal,
    headers: { "Content-Type": "application/json", Authorization: `Bearer ${key}` },
    body: JSON.stringify({
      model: OPENROUTER_MODEL, temperature: 0.1, max_tokens: maxTokens,
      reasoning: { enabled: thinking, exclude: true },
      messages,
    }),
  });
  let data;
  try {
    data = await response.json();
  } catch (error) {
    if (signal.aborted) throw error;
    if (response.ok) throw new Error("The response was not valid JSON.");
  }
  const choice = data?.choices?.[0];
  const error = data?.error || choice?.error;
  if (!response.ok) {
    throw new Error(`HTTP ${response.status}.${error?.message ? ` ${error.message}` : ""}`);
  }
  if (error || choice?.finish_reason === "error") {
    throw new Error(error?.message || "The model could not complete the request.");
  }
  const content = choice?.message?.content;
  return Array.isArray(content) ? content.map(part => part.text || "").join("") : (content ?? "");
}

const imageMsg = b64 => ({ type: "image_url", image_url: { url: `data:image/jpeg;base64,${b64}` } });

// Which clockwise rotation (0/90/180/270) makes the sheet upright?
// macOS with the optional helper (orient/orient): on-device Apple Vision. Otherwise: a quick model question.
async function findRotation(b64, signal) {
  if (fs.existsSync(ORIENT_BIN)) {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), "mathcheck-"));
    const inPath = path.join(dir, "in.jpg"), outPath = path.join(dir, "out.jpg");
    try {
      fs.writeFileSync(inPath, Buffer.from(b64, "base64"));
      const out = await new Promise((resolve, reject) =>
        execFile(ORIENT_BIN, [inPath, outPath], { timeout: 20000 }, (e, stdout) => e ? reject(e) : resolve(stdout)));
      const [deg, ...scores] = out.trim().split(" ");
      return { degrees: Number(deg) || 0, method: `Apple Vision (scores ${scores.join(" ")})` };
    } catch (e) {
      log(`orientation helper failed (${e.message}); falling back to the model`);
    } finally {
      fs.rmSync(dir, { recursive: true, force: true });
    }
  }
  const provider = selectProvider();
  if (!provider) return { degrees: 0, method: "none" };
  const answer = (await provider.complete(provider.key, [{ role: "user", content: [{ type: "text", text: ORIENT_PROMPT }, imageMsg(b64)] }],
    { thinking: false, maxTokens: 20, signal })).toLowerCase();
  // The top of the writing points to that edge → rotate clockwise by this much to make it upright.
  const degrees = /right/.test(answer) ? 270 : /left/.test(answer) ? 90 : /bottom/.test(answer) ? 180 : 0;
  return { degrees, method: `model ("${answer.trim().slice(0, 12)}")` };
}

async function orient(req, res) {
  let input;
  try { input = await readJSON(req); } catch (e) { return send(res, e.code || 400, { error: e.message }); }
  const g = guard(res, 30000);
  const t0 = Date.now();
  try {
    const r = await findRotation(input.image || "", g.signal);
    log(`orientation: turn ${r.degrees}° via ${r.method} in ${((Date.now() - t0) / 1000).toFixed(1)} s`);
    send(res, 200, r);
  } catch (e) {
    if (g.signal.aborted && !g.timedOut) return;
    log(`orientation skipped: ${e.message}`);
    send(res, 200, { degrees: 0, method: "skipped" });
  } finally { g.done(); }
}

async function check(req, res) {
  let input;
  try { input = await readJSON(req); } catch (e) { return send(res, e.code || 400, { error: e.message }); }
  const provider = selectProvider();
  if (!provider) return send(res, 500, { error: MISSING_KEY });
  const { name, model, key, complete } = provider;

  const q = (input.question || "").trim();
  const userText = q ? `The problem being solved is: ${q}\nCheck the handwritten working in this photo.`
                     : "Check the handwritten maths in this photo.";
  const g = guard(res, 150000);
  const started = Date.now();
  log(`check: image ${(input.image || "").length * 3 / 4 / 1024 | 0} KB ${input.size || ""}, turned ${input.degrees || 0}°, ` +
      `${input.careful ? "careful (thinking on)" : "fast (thinking off)"}; sending to ${model}…`);
  try {
    const content = await complete(key, [
      { role: "system", content: SYSTEM_PROMPT },
      { role: "user", content: [{ type: "text", text: userText }, imageMsg(input.image)] },
    ], { thinking: !!input.careful, signal: g.signal });
    const result = extractJSON(content);
    log(`${name} replied after ${((Date.now() - started) / 1000).toFixed(1)} s; verdict: ${result ? result.verdict : "could not parse reply"}`);
    send(res, 200, { result, raw: content, seconds: (Date.now() - started) / 1000, model });
  } catch (e) {
    if (g.timedOut) { log(`${name} took over 150 s; gave up`); return send(res, 504, { error: `${name} took over 150 seconds and was stopped. Try again with the sheet clear and well lit.` }); }
    if (g.signal.aborted) return log("browser stopped the check");
    log(`error: ${e.message}`);
    send(res, 502, { error: name === "MiniMax" ? `Could not reach MiniMax: ${e.message}` : `OpenRouter request failed. ${e.message}` });
  } finally { g.done(); }
}

const server = http.createServer((req, res) => {
  if (req.method === "POST" && req.url === "/api/orient") return void orient(req, res);
  if (req.method === "POST" && req.url === "/api/check") return void check(req, res);
  if (req.method === "GET" && (req.url === "/" || req.url === "/index.html")) {
    res.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
    return void fs.createReadStream(path.join(__dirname, "index.html")).pipe(res);
  }
  res.writeHead(404); res.end("Not found");
});

server.listen(PORT, "127.0.0.1", () => {
  console.log(`MathCheck web is running at http://localhost:${PORT}`);
  const provider = selectProvider();
  console.log(provider ? `Using ${provider.name} model ${provider.model}.` : MISSING_KEY);
  console.log(fs.existsSync(ORIENT_BIN) ? "Orientation: Apple Vision helper (on-device)." : "Orientation: quick model check (no on-device helper on this computer).");
  console.log("Keep this window open. Close it (or press Ctrl+C) to stop the server.");
});
