import assert from "node:assert/strict";
import test from "node:test";
import { setImmediate as settle } from "node:timers/promises";
import { fileURLToPath } from "node:url";
import { buildSync } from "esbuild";

// Keep the real display, capture and embedded-camera lifecycles. Replace only
// browser media, transport and the short-lived signaling service.
const { outputFiles } = buildSync({
  stdin: {
    resolveDir: fileURLToPath(new URL("../app/relay/", import.meta.url)),
    contents: [
      'export * from "./pair/display";', 'export * from "./pair/peer";',
      'export * from "./capture/session";', 'export * from "./solver/camera";',
    ].join("\n"),
  },
  bundle: true, format: "cjs", write: false,
});

class Track extends EventTarget {
  kind = "video";
  enabled = true;
  readyState = "live";
  constructor(read) { super(); this.read = read; }
  frame() { return this.enabled && this.readyState === "live" ? this.read() : null; }
  clone() { return new Track(this.read); }
  stop() { this.readyState = "ended"; }
}

class Stream {
  constructor(tracks) { this.tracks = tracks; }
  getTracks() { return this.tracks; }
  getVideoTracks() { return this.tracks; }
}

test("one pairing and one camera survive repeated Relay / native scanner round trips", async t => {
  let frame = 0, opens = 0;
  const pairing = [];
  const camera = new Track(() => frame);
  const preview = new Stream([camera]);
  const sender = { async replaceTrack(track) { this.track = track; } };
  const wire = () => sender.track?.frame() ?? null;
  const channel = receive => ({
    readyState: "open", label: "relay", close() { this.readyState = "closed"; },
    send(data) { queueMicrotask(() => receive().onmessage({ data })); },
  });
  const control = channel(() => remote);
  const remote = channel(() => control);
  const capturePeer = {
    getTransceivers: () => [{ receiver: { track: { kind: "video" } }, sender }],
    setRemoteDescription() {}, createAnswer() { return { sdp: "answer" }; }, close() {},
  };
  class DisplayPeer {
    iceGatheringState = "complete";
    addTransceiver() {}
    createDataChannel() { return control; }
    createOffer() { return { sdp: "v=0\r\na=candidate:loopback\r\n" }; }
    setLocalDescription(d) { this.localDescription = d; }
    setRemoteDescription() {
      this.ontrack({ track: new Track(wire) });
      capturePeer.ondatachannel({ channel: remote });
      control.onopen();
    }
    close() {}
  }
  let offer, answer;
  async function request(_, { body }) {
    const data = JSON.parse(body);
    if (data.action === "create") {
      pairing.push("create");
      offer = data.offer;
      return Response.json({ code: "012345", token: "display", expiresAt: Date.now() + 300000 });
    }
    if (data.action === "join") {
      pairing.push(data.code);
      return Response.json({ token: "capture", offer });
    }
    if (data.action === "answer") answer = data.answer;
    return Response.json({ answer });
  }
  const bundle = {};
  t.mock.timers.enable({ apis: ["setTimeout", "Date"], now: Date.now() });
  const load = new Function("module", "fetch", "RTCPeerConnection", "MediaStream", outputFiles[0].text);
  load(bundle, request, DisplayPeer, Stream);
  const { connectDisplay, createCaptureSession, pairRequest, bindCamera } = bundle.exports;
  let capture, display;
  const link = connectDisplay("", next => { display = next; });
  await settle();
  const session = createCaptureSession(display.code, {
    createPeer: () => capturePeer, gatherSdp: async (_, d) => d.sdp, pairRequest,
    async getCamera() { opens++; return preview; },
  }, next => { capture = next; });
  t.after(() => { link.close(); session.close(); });
  await session.connect(true);
  t.mock.timers.tick(1500);
  await settle();

  function checkStandby() {
    assert.equal(display.phase, "paired");
    assert.equal(display.stream, null);
    assert.equal(wire(), null);
    assert.equal(capture.phase, "connected");
    assert.equal(capture.stream, preview);
    assert.equal(camera.frame(), frame);
  }
  checkStandby();
  t.mock.timers.tick(6 * 60_000); // The one-time pairing code has expired.
  await settle();
  checkStandby();
  for (let i = 0; i < 12; i++) {
    link.setMode(true);
    await settle();
    assert.ok(display.stream);
    const devices = {};
    const adapter = bindCamera(devices);
    adapter.setStream(display.stream);
    const [track] = (await devices.getUserMedia({ video: true, audio: false })).getVideoTracks();
    frame++;
    assert.equal(track.frame(), frame);
    if (i % 2 === 0) track.stop(); // Native scanner exit vs. direct iframe removal.
    adapter.dispose();
    assert.equal(track.readyState, "ended");
    link.setMode(false);
    await settle();
    checkStandby();
  }
  assert.equal(opens, 1);
  assert.deepEqual(pairing, ["create", "012345"]);
  link.close();
  await settle();
  assert.equal(camera.readyState, "ended");
});
