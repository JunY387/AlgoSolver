/* eslint-disable @typescript-eslint/no-require-imports -- Offline CommonJS test harness. */
const assert = require("node:assert/strict");
const { readFileSync } = require("node:fs");
const { resolve } = require("node:path");
const test = require("node:test");
const ts = require("typescript");
/* eslint-enable @typescript-eslint/no-require-imports */

// Supply deterministic camera pixels to the actual crop, sampling and gate code.
// No camera permissions, network, or browser are required.
function canvas() {
  let pixels;
  return {
    getContext: () => ({
      drawImage(video, left, top, width, height, _x, _y, outWidth, outHeight) {
        pixels = new Uint8ClampedArray(outWidth * outHeight * 4);
        for (let y = 0; y < outHeight; y++) {
          for (let x = 0; x < outWidth; x++) {
            const value = video.pixel(left + (x + .5) * width / outWidth, top + (y + .5) * height / outHeight);
            const index = (y * outWidth + x) * 4;
            pixels.fill(value, index, index + 3);
            pixels[index + 3] = 255;
          }
        }
      },
      getImageData: () => ({ data: pixels }),
    }),
  };
}

const source = readFileSync(resolve(__dirname, "../app/camera.ts"), "utf8");
const { outputText } = ts.transpileModule(source, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
});
const camera = {};
new Function("exports", "document", outputText)(camera, { createElement: canvas });
const read = camera.makeFrameReader();
const viewport = { width: 960, height: 540, fit: "contain" };
function frame(pixel = () => 210, zoom = 1, statement = true) {
  const result = read({ videoWidth: 1920, videoHeight: 1080, pixel }, zoom, viewport, statement);
  assert.ok(result);
  return result;
}

function shouldCapture(before, after) {
  const gate = new camera.AutoScanGate();
  gate.complete(before, "detected", 0);
  assert.equal(gate.shouldScan(after, 3000, true), false);
  assert.equal(gate.shouldScan(after, 3500, true), false);
  return gate.shouldScan(after, 4100, true);
}

test("statement changes at either edge and the bottom of the preview trigger capture", () => {
  const initial = frame();
  for (const [left, top] of [[0, 140], [1680, 140], [1680, 1020]]) {
    const updated = frame((x, y) => x >= left && x < left + 220 && y >= top && y < top + 40 ? 165 : 210);
    assert.equal(shouldCapture(initial, updated), true, `missed region at ${left},${top}`);
  }
});

test("editor changes on either side are visible and zoom excludes out-of-frame activity", () => {
  const left = (x, y) => x < 180 && y < 320 ? 45 : 210;
  const right = (x, y) => x > 1700 && y > 500 ? 45 : 210;
  for (const pixel of [left, right]) {
    assert.equal(shouldCapture(frame(undefined, 1, false), frame(pixel, 1, false)), true);
    assert.equal(shouldCapture(frame(undefined, 2), frame(pixel, 2)), false);
  }
  assert.equal(shouldCapture(frame(undefined, 2), frame(x => x > 1340 ? 45 : 210, 2)), true);
});

test("exposure drift and a small blinking caret do not repeatedly rescan an unchanged page", () => {
  const caret = frame((x, y) => x > 1710 && x < 1730 && y > 445 && y < 490 ? 0 : 225);
  assert.equal(shouldCapture(frame(), caret), false);
  assert.equal(shouldCapture(caret, frame()), false);
});

test("sparse text crossing several tiles triggers a turn, a small text shift does not", () => {
  // Low contrast after scaling: no single tile changes enough to qualify.
  const lines = (offset, top) => frame((x, y) => x >= offset && x < offset + 800 &&
    (x - offset) % 160 < 80 && y >= top && y < top + 60 ? 90 : 50);
  const first = lines(80, 200);
  assert.equal(shouldCapture(first, lines(80, 680)), true);
  assert.equal(shouldCapture(first, lines(94, 200)), false);
  assert.equal(shouldCapture(first, first), false);
});

test("a scrolling panel on the far right must settle before a new capture", () => {
  const gate = new camera.AutoScanGate();
  gate.complete(frame(), "detected", 0);
  const first = frame((x, y) => x >= 1760 && y < 180 ? 50 : 210);
  const second = frame((x, y) => x >= 1760 && y >= 180 && y < 360 ? 50 : 210);
  assert.equal(gate.shouldScan(first, 3000), false);
  assert.equal(gate.shouldScan(second, 4100), false);
  assert.equal(gate.shouldScan(second, 5200), true);
});

test("a moving page restarts settling, repeated pages are skipped until an explicit reset", () => {
  const first = frame();
  const moving = frame(x => x < 960 ? 30 : 210);
  const next = frame(x => x > 960 ? 30 : 210);
  const gate = new camera.AutoScanGate();
  gate.complete(first, "detected", 0);
  assert.equal(gate.shouldScan(moving, 3000, true), false);
  assert.equal(gate.shouldScan(next, 4000, true), false);
  assert.equal(gate.shouldScan(next, 5100, true), true);
  gate.complete(next, "detected", 5200);
  assert.equal(gate.shouldScan(first, 8000, true), false);
  assert.equal(gate.shouldScan(first, 9100, true), false);
  gate.resetScene(next);
  assert.equal(gate.shouldScan(first, 9200, true), false);
  assert.equal(gate.shouldScan(first, 10300, true), true);
});
