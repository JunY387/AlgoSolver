import assert from "node:assert/strict";
import test from "node:test";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";
import { buildSync } from "esbuild";
import { createElement } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import { bindCamera } from "../app/relay/solver/camera.ts";

test("Relay renders the canonical route without bundling a solver or scanner of its own", () => {
  const build = buildSync({
    entryPoints: [fileURLToPath(new URL("../app/relay/solver/frame.tsx", import.meta.url))],
    loader: { ".module.css": "empty" }, jsx: "automatic", bundle: true, metafile: true,
    packages: "external", platform: "node", format: "cjs", write: false,
  });
  const result = {};
  new Function("module", "require", build.outputFiles[0].text)(result, createRequire(import.meta.url));
  const html = renderToStaticMarkup(createElement(result.exports.default, { stream: null, onBack() {} }));
  assert.match(html, /<iframe [^>]*src="\/algo-solver"/);
  assert.match(html, /camera &#x27;none&#x27;/);
  assert.match(html, /microphone &#x27;none&#x27;/);
  assert.doesNotMatch(Object.keys(build.metafile.inputs).join(" "), /scan-session|display-snapshot|scanner\.tsx/);
});

class Track extends EventTarget {
  readyState = "live";
  enabled = true;
  muted = false;
  clone() { return new Track(); }
  stop() { this.readyState = "ended"; }
}

class Stream {
  constructor(tracks) { this.tracks = tracks; }
  getVideoTracks() { return this.tracks; }
}

const request = { audio: false, video: { facingMode: "environment" } };

function setup(t) {
  const previous = globalThis.MediaStream;
  globalThis.MediaStream = Stream;
  const source = new Track();
  const hardware = { getUserMedia: () => assert.fail("hardware opened on display") };
  const devices = Object.create(hardware);
  const adapter = bindCamera(devices);
  t.after(() => {
    adapter.dispose();
    if (previous) globalThis.MediaStream = previous;
    else delete globalThis.MediaStream;
  });
  return { source, hardware, devices, adapter, stream: new Stream([source]) };
}

test("only the embedded scanner borrows a video track and never receives audio", async t => {
  const { source, hardware, devices, adapter, stream } = setup(t);
  adapter.setStream(stream);
  await assert.rejects(devices.getUserMedia({ video: true, audio: true }), { name: "NotAllowedError" });
  const [first] = (await devices.getUserMedia(request)).getVideoTracks();
  assert.notEqual(first, source);
  first.stop();
  const [second] = (await devices.getUserMedia(request)).getVideoTracks();
  assert.equal(second.readyState, "live");
  adapter.dispose();
  assert.equal(second.readyState, "ended");
  assert.equal(source.readyState, "live");
  assert.equal(devices.getUserMedia, hardware.getUserMedia);
});

test("opening a scanner before pairing waits for live video and disconnect clears its preview", async t => {
  const { source, devices, adapter, stream } = setup(t);
  const waiting = devices.getUserMedia(request);
  source.muted = true;
  adapter.setStream(stream);
  source.muted = false;
  source.dispatchEvent(new Event("unmute"));
  const [track] = (await waiting).getVideoTracks();
  let ended = 0;
  track.addEventListener("ended", () => ++ended);
  adapter.setStream(null);
  assert.equal(ended, 1);
  assert.equal(track.readyState, "ended");
  assert.equal(source.readyState, "live");
  const retry = devices.getUserMedia(request);
  adapter.dispose();
  await assert.rejects(retry, { name: "AbortError" });
});

test("video loss stops the borrowed track while Relay retains the connection", async t => {
  const { source, devices, adapter, stream } = setup(t);
  adapter.setStream(stream);
  const [track] = (await devices.getUserMedia(request)).getVideoTracks();
  source.dispatchEvent(new Event("mute"));
  assert.equal(track.readyState, "ended");
  assert.equal(source.readyState, "live");
});
