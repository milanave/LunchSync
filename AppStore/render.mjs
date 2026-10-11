#!/usr/bin/env node
// Renders the App Store screenshot set defined in manifest.json.
//
//   node AppStore/render.mjs            # render everything
//   node AppStore/render.mjs duo        # only shots whose platform/id matches
//   node AppStore/render.mjs iphone-01  # single shot
//
// A different shot list can be rendered with --manifest=<file> (resolved next to
// this script). Give a variant manifest its own `out` dirs so it renders
// somewhere harmless instead of over the real sets. Each manifest gets its own
// contact sheet (manifest-foo.json → AppStore/preview-foo.html).
//
// Ported from ~/Dev/Upcoming/Upcoming/AppStore/render.mjs (Chilltacular).
//
// Each shot is composed by template/screenshot.html (headless Chrome at the
// exact App Store pixel size), then rewritten as RGB PNG — App Store Connect
// rejects PNGs that carry an alpha channel, and Chrome always emits RGBA.
// Each platform's `out` dir is relative to AppStore/. The iPhone set lands in
// fastlane/screenshots/en-US, where deliver infers the device family from the
// pixel dimensions and orders shots by filename. The Duo sets land in
// AppStore/out/duo for a manual upload: the ASC API has no Duo display type,
// and deliver rejects screenshot sizes it doesn't know.

import { readFileSync, writeFileSync, mkdirSync, existsSync, readdirSync, unlinkSync, mkdtempSync, rmSync } from "node:fs";
import { spawn } from "node:child_process";
import { deflateSync, inflateSync, crc32 } from "node:zlib";
import { join, resolve, dirname } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { tmpdir } from "node:os";

const ROOT = dirname(fileURLToPath(import.meta.url));
const CHROME = process.env.CHROME ||
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";

if (!existsSync(CHROME)) {
  console.error(`Chrome not found at ${CHROME} — set CHROME=/path/to/chrome`);
  process.exit(1);
}

const argv = process.argv.slice(2);
const manifestFile = (argv.find(a => a.startsWith("--manifest=")) || "").slice("--manifest=".length) || "manifest.json";
const filter = argv.find(a => !a.startsWith("--"));

const manifestPath = join(ROOT, manifestFile);
if (!existsSync(manifestPath)) {
  console.error(`Manifest not found: ${manifestPath}`);
  process.exit(1);
}
const manifest = JSON.parse(readFileSync(manifestPath, "utf8"));

// manifest.json → preview.html; manifest-cpp-games.json → preview-cpp-games.html
const previewFile = manifestFile === "manifest.json"
  ? "preview.html"
  : `preview-${manifestFile.replace(/^manifest-/, "").replace(/\.json$/, "")}.html`;
const setLabel = manifest.label || manifestFile;

const shots = manifest.shots.filter(s => !filter || `${s.platform}-${s.id}`.includes(filter));
if (shots.length === 0) {
  console.error(`No shots match "${filter}" in ${manifestFile}.`);
  process.exit(1);
}
console.log(`${setLabel} — ${shots.length} shot(s) from ${manifestFile}\n`);

// Full render: clear previously rendered finals first so renamed/removed shots
// don't linger and get uploaded by deliver.
if (!filter) {
  const prefixes = Object.values(manifest.platforms).map(p => p.prefix);
  for (const p of Object.values(manifest.platforms)) {
    const dir = resolve(ROOT, p.out);
    if (!existsSync(dir)) continue;
    for (const f of readdirSync(dir)) {
      if (prefixes.some(px => f.startsWith(`${px}-`)) && f.endsWith(".png")) unlinkSync(join(dir, f));
    }
  }
}

const work = mkdtempSync(join(tmpdir(), "lunchsyncshots-"));
const profile = join(work, "profile");
// Screenshots use screenshot.html (one framed capture). A platform can name
// another template; placement.html composes several devices from `devices`.
const templateURL = name => pathToFileURL(join(ROOT, "template", name || "screenshot.html")).href;

let placeholders = 0;
let failures = 0;

for (const shot of shots) {
  const plat = manifest.platforms[shot.platform];
  const { width, height } = plat;

  const params = new URLSearchParams({
    platform: shot.platform,
    layout: shot.layout || "bleed",
    headline: shot.headline || "",
    sub: shot.sub || "",
    accent: shot.accent || "#B7791F",
    dims: `${width} × ${height}`,
  });
  if (shot.eyebrow) params.set("eyebrow", shot.eyebrow);
  if (shot.wordmark) params.set("wordmark", "1");

  // A shot frames either one capture (`raw`) or a composition (`devices`).
  // Composition raws are reused screenshot captures, so no size check here.
  let hasRaw;
  if (shot.devices) {
    const devices = shot.devices.map(d => {
      const found = existsSync(join(ROOT, "raw", d.raw));
      return { ...d, label: d.raw, raw: found ? `../raw/${d.raw}` : null };
    });
    hasRaw = devices.every(d => d.raw);
    params.set("devices", JSON.stringify(devices));
  } else {
    const rawPath = join(ROOT, "raw", shot.raw);
    hasRaw = existsSync(rawPath);
    if (hasRaw) warnIfOffSize(rawPath, shot, width, height);
    params.set("rawLabel", `AppStore/raw/${shot.raw}`);
    if (hasRaw) params.set("raw", `../raw/${shot.raw}`);
  }
  if (!hasRaw) placeholders++;

  const outDir = resolve(ROOT, plat.out);
  mkdirSync(outDir, { recursive: true });
  const outFile = join(outDir, `${plat.prefix}-${shot.id}.png`);
  const shotTmp = join(work, `${shot.platform}-${shot.id}.png`);

  try {
    await chromeShot([
      "--headless=new",
      `--user-data-dir=${profile}`,
      "--no-first-run",
      "--no-default-browser-check",
      "--disable-extensions",
      "--disable-gpu",
      "--hide-scrollbars",
      "--force-device-scale-factor=1",
      `--window-size=${width},${height}`,
      `--screenshot=${shotTmp}`,
      `${templateURL(plat.template)}?${params.toString()}`,
    ], shotTmp);

    const flat = stripAlpha(readFileSync(shotTmp), width, height);
    writeFileSync(outFile, flat);
    const kb = Math.round(flat.length / 1024);
    console.log(`  ✓ ${plat.prefix}-${shot.id}.png  ${width}×${height}  ${kb} KB${hasRaw ? "" : "  (placeholder)"}`);
  } catch (err) {
    failures++;
    console.error(`  ✗ ${shot.platform}-${shot.id}: ${err.message}`);
  }
}

// Chrome's new headless mode reliably WRITES the screenshot but (on some
// Chrome/macOS combos) never exits afterwards. Watch stderr for its
// "bytes written to file" confirmation, then kill the process ourselves.
function chromeShot(args, expectFile) {
  return new Promise((resolvePromise, rejectPromise) => {
    const child = spawn(CHROME, args, { stdio: ["ignore", "ignore", "pipe"] });
    let log = "";
    const timer = setTimeout(() => {
      child.kill("SIGKILL");
      rejectPromise(new Error("Chrome timed out\n" + tail(log)));
    }, 30_000);
    const finish = () => {
      clearTimeout(timer);
      setTimeout(() => { child.kill("SIGKILL"); resolvePromise(); }, 150);
    };
    child.stderr.on("data", d => {
      log += d;
      if (/bytes written to file/.test(log)) finish();
    });
    child.on("exit", () => {
      clearTimeout(timer);
      if (existsSync(expectFile)) resolvePromise();
      else rejectPromise(new Error("Chrome exited without writing a screenshot\n" + tail(log)));
    });
    child.on("error", e => { clearTimeout(timer); rejectPromise(e); });
  });
}

function tail(s) { return s.trim().split("\n").slice(-4).join("\n"); }

// Raws should be the simulator's native capture at the store size. The template
// still renders an off-size raw (object-fit: cover crops it), so this only warns.
// It matters most on the Duo, where a capture taken in the wrong pose or
// orientation comes out at the other display's size, or rotated.
function warnIfOffSize(path, shot, width, height) {
  const head = readFileSync(path).subarray(0, 24);
  if (head.toString("ascii", 12, 16) !== "IHDR") return;
  const w = head.readUInt32BE(16), h = head.readUInt32BE(20);
  if (w !== width || h !== height) {
    console.warn(`  ⚠ raw/${shot.raw} is ${w}×${h}; ${shot.platform} expects ${width}×${height}`);
  }
}

rmSync(work, { recursive: true, force: true });

const byPlat = {};
for (const s of shots) byPlat[s.platform] = (byPlat[s.platform] || 0) + 1;
console.log(`\nRendered ${shots.length - failures}/${shots.length} — ` +
  Object.entries(byPlat).map(([k, v]) => `${v} ${k}`).join(" · "));
if (placeholders) console.log(`⚠ ${placeholders} placeholder(s) — drop captures in AppStore/raw/ and re-run.`);

// Contact sheet for eyeballing the whole set, one row per platform:
// AppStore/preview.html
const sections = Object.entries(manifest.platforms).map(([key, p]) => {
  const cards = manifest.shots.filter(s => s.platform === key).map(s => {
    const rel = `${p.out}/${p.prefix}-${s.id}.png`;
    return `<figure><img src="${rel}"><figcaption>${s.id}<br><small>${s.headline}</small></figcaption></figure>`;
  }).join("\n");
  if (!cards) return "";
  const how = p.upload === "manual"
    ? `manual upload from <code>AppStore/${p.out}</code>`
    : "uploaded by <code>fastlane ios store_page</code>";
  return `<h2>${key} <small>${p.width} × ${p.height} · ${how}</small></h2>\n<div class="grid">\n${cards}\n</div>`;
}).join("\n");
writeFileSync(join(ROOT, previewFile), `<!DOCTYPE html>
<meta charset="utf-8"><title>Lunch Sync — ${setLabel}</title>
<style>
  body { background:#2a2820; color:#f6efdc; font:15px system-ui; margin:0; padding:40px; }
  h1 { font-weight:800; }
  h2 { margin:44px 0 18px; font-weight:750; }
  h2 small { font-weight:500; opacity:.65; font-size:15px; margin-left:10px; }
  .grid { display:flex; flex-wrap:wrap; gap:28px; align-items:flex-start; }
  figure { margin:0; }
  img { height:460px; border-radius:12px; box-shadow:0 12px 40px rgba(0,0,0,.5); display:block; }
  figcaption { margin-top:10px; opacity:.8; max-width:420px; }
  small { opacity:.7; }
</style>
<h1>Lunch Sync — ${setLabel}</h1>
<p>Regenerated by <code>node AppStore/render.mjs${manifestFile === "manifest.json" ? "" : ` --manifest=${manifestFile}`}</code> · ${manifest.shots.length} shots</p>
${sections}
`);
console.log(`Contact sheet → AppStore/${previewFile}`);
if (failures) process.exit(1);

// ---------- PNG alpha strip (RGBA → RGB, no dependencies) ----------
// Parses the PNG Chrome wrote, undoes scanline filtering, drops the alpha
// byte, refilters (choosing None/Sub/Up per line by the standard minimum
// absolute-sum heuristic), and re-deflates. Verifies dimensions on the way.

function stripAlpha(png, expectW, expectH) {
  const SIG = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
  if (!png.subarray(0, 8).equals(SIG)) throw new Error("not a PNG");

  let pos = 8, ihdr = null;
  const idat = [];
  while (pos < png.length) {
    const len = png.readUInt32BE(pos);
    const type = png.toString("ascii", pos + 4, pos + 8);
    const data = png.subarray(pos + 8, pos + 8 + len);
    if (type === "IHDR") ihdr = data;
    else if (type === "IDAT") idat.push(data);
    else if (type === "IEND") break;
    pos += 12 + len;
  }
  const w = ihdr.readUInt32BE(0), h = ihdr.readUInt32BE(4);
  const bitDepth = ihdr[8], colorType = ihdr[9], interlace = ihdr[12];
  if (w !== expectW || h !== expectH) throw new Error(`rendered ${w}×${h}, expected ${expectW}×${expectH}`);
  if (bitDepth !== 8 || interlace !== 0) throw new Error(`unsupported PNG (depth ${bitDepth}, interlace ${interlace})`);
  if (colorType === 2) return png; // already RGB
  if (colorType !== 6) throw new Error(`unsupported color type ${colorType}`);

  const raw = inflateSync(Buffer.concat(idat));
  const srcStride = w * 4, dstStride = w * 3;
  const recon = Buffer.alloc(srcStride);
  const prior = Buffer.alloc(srcStride);
  const rgbPrior = Buffer.alloc(dstStride);
  const out = Buffer.alloc(h * (1 + dstStride));

  for (let y = 0; y < h; y++) {
    const f = raw[y * (srcStride + 1)];
    const line = raw.subarray(y * (srcStride + 1) + 1, (y + 1) * (srcStride + 1));
    for (let i = 0; i < srcStride; i++) {
      const a = i >= 4 ? recon[i - 4] : 0;   // left
      const b = prior[i];                     // up
      const c = i >= 4 ? prior[i - 4] : 0;    // up-left
      let v = line[i];
      if (f === 1) v += a;
      else if (f === 2) v += b;
      else if (f === 3) v += (a + b) >> 1;
      else if (f === 4) {
        const p = a + b - c, pa = Math.abs(p - a), pb = Math.abs(p - b), pc = Math.abs(p - c);
        v += (pa <= pb && pa <= pc) ? a : (pb <= pc ? b : c);
      }
      recon[i] = v & 0xff;
    }

    // Drop alpha, then pick the cheapest filter for the RGB line.
    const rgb = Buffer.alloc(dstStride);
    for (let x = 0; x < w; x++) {
      rgb[x * 3] = recon[x * 4];
      rgb[x * 3 + 1] = recon[x * 4 + 1];
      rgb[x * 3 + 2] = recon[x * 4 + 2];
    }
    let best = null, bestSum = Infinity, bestF = 0;
    for (const cf of [0, 1, 2]) {
      const enc = Buffer.alloc(dstStride);
      let sum = 0;
      for (let i = 0; i < dstStride; i++) {
        const left = i >= 3 ? rgb[i - 3] : 0;
        const up = rgbPrior[i];
        const d = cf === 0 ? rgb[i] : cf === 1 ? rgb[i] - left : rgb[i] - up;
        enc[i] = d & 0xff;
        const s = enc[i];
        sum += s < 128 ? s : 256 - s;
      }
      if (sum < bestSum) { bestSum = sum; best = enc; bestF = cf; }
    }
    out[y * (1 + dstStride)] = bestF;
    best.copy(out, y * (1 + dstStride) + 1);

    recon.copy(prior);
    rgb.copy(rgbPrior);
  }

  const newIhdr = Buffer.from(ihdr);
  newIhdr[9] = 2; // color type: truecolor, no alpha
  return Buffer.concat([
    SIG,
    chunk("IHDR", newIhdr),
    chunk("IDAT", deflateSync(out, { level: 9 })),
    chunk("IEND", Buffer.alloc(0)),
  ]);
}

function chunk(type, data) {
  const head = Buffer.alloc(8);
  head.writeUInt32BE(data.length, 0);
  head.write(type, 4, "ascii");
  const crc = Buffer.alloc(4);
  crc.writeUInt32BE(crc32(Buffer.concat([Buffer.from(type, "ascii"), data])) >>> 0, 0);
  return Buffer.concat([head, data, crc]);
}
