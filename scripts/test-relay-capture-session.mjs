import assert from "node:assert/strict";
import test from "node:test";
import { setImmediate as settle } from "node:timers/promises";
import { createCaptureSession } from "../app/relay/capture/session.ts";

function videoTrack() {
  return {
    kind: "video", readyState: "live", clone: videoTrack,
    stop() { this.readyState = "ended"; },
  };
}

function fixture(t, overrides = {}) {
  const calls = [], messages = [], replacements = [], cameras = [];
  const video = {
    receiver: { track: { kind: "video" } }, direction: "recvonly",
    sender: { async replaceTrack(track) { replacements.push(track); } },
  };
  const peer = {
    getTransceivers: () => [video],
    async setRemoteDescription(desc) { assert.deepEqual(desc, { type: "offer", sdp: "offer" }); },
    async createAnswer() { return { type: "answer", sdp: "answer" }; },
    close() { this.closed = true; },
  };
  const channel = {
    label: "relay", readyState: "open",
    send(data) { messages.push(data); },
    close() { this.readyState = "closed"; },
  };
  const env = {
    createPeer: () => peer,
    async pairRequest(action, data) {
      calls.push({ action, ...data });
      if (action === "join") return { token: "secret", offer: "offer" };
    },
    async gatherSdp(_peer, desc) { return desc.sdp; },
    async getCamera() {
      const track = videoTrack();
      cameras.push(track);
      return { getTracks: () => [track], getVideoTracks: () => [track] };
    },
    ...overrides,
  };
  let state;
  const session = createCaptureSession("023456", env, value => { state = value; });
  t.after(() => session.close());
  return {
    session, peer, video, channel, calls, cameras, messages, replacements, get state() { return state; },
    async pair(camera) {
      await session.connect(camera);
      peer.ondatachannel({ channel });
      channel.onopen();
    },
    receive(data) { channel.onmessage({ data }); },
  };
}

test("one pairing leaves preview local and transfers video only for Algo Solver", async t => {
  const f = fixture(t);
  await f.pair(true);
  assert.equal(f.video.direction, "sendonly");
  assert.deepEqual(f.calls, [
    { action: "join", code: "023456" },
    { action: "answer", code: "023456", token: "secret", answer: "answer" },
  ]);
  f.receive("relay");
  f.receive("unrecognized");
  assert.equal(f.replacements.length, 0);
  assert.deepEqual(f.messages, ["standby"]);
  const preview = f.state.stream;
  for (let i = 0; i < 2; ++i) {
    f.receive("algo");
    f.receive("algo");
    await settle();
    const outgoing = f.replacements.at(-1);
    assert.notEqual(outgoing, f.cameras[0]);
    assert.equal(outgoing.readyState, "live");
    assert.equal(f.state.live, true);
    f.receive("relay");
    assert.equal(outgoing.readyState, "ended");
    assert.equal(f.replacements.at(-1), null);
    await settle();
    assert.equal(f.state.stream, preview);
    assert.equal(f.cameras[0].readyState, "live");
    assert.equal(f.cameras.length, 1);
  }
  assert.deepEqual(f.messages, ["standby", "live", "standby", "live", "standby"]);
  f.receive("bye");
  assert.equal(f.cameras[0].readyState, "ended");
  assert.equal(f.peer.closed, true);
  assert.equal(f.state.phase, "idle");
});

test("camera-off pairing never lets the remote peer open or resume a local camera", async t => {
  const f = fixture(t);
  await f.pair(false);
  f.receive("algo");
  await settle();
  assert.equal(f.cameras.length, 0);
  assert.equal(f.messages.at(-1), "off");
  await f.session.openCamera();
  assert.equal(f.state.live, true);
  const outgoing = f.replacements.at(-1);
  f.session.stopCamera("后台");
  await settle();
  assert.equal(outgoing.readyState, "ended");
  assert.equal(f.state.phase, "connected");
  assert.equal(f.state.message, "后台");
  assert.equal(f.messages.at(-1), "off");
  f.receive("relay");
  f.receive("algo");
  await settle();
  assert.equal(f.cameras.length, 1);
  assert.equal(f.state.stream, null);
  await f.session.openCamera();
  f.cameras[1].onended();
  await settle();
  assert.equal(f.state.stream, null);
  assert.equal(f.messages.at(-1), "off");
});

test("returning during a pending track update cancels its live status", async t => {
  const f = fixture(t);
  await f.pair(true);
  f.receive("algo");
  f.receive("relay");
  await settle();
  assert.equal(f.replacements[0].readyState, "ended");
  assert.equal(f.state.live, false);
  assert.ok(!f.messages.includes("live"));
  assert.equal(f.cameras[0].readyState, "live");
});

test("camera permission denial leaves the pairing code available", async t => {
  const f = fixture(t, { async getCamera() { throw new Error("未授权"); } });
  await f.session.connect(true);
  assert.equal(f.state.phase, "idle");
  assert.equal(f.state.message, "未授权");
  assert.deepEqual(f.calls, []);
});

test("cancelling while permission is pending disposes the late stream without pairing", async t => {
  const f = fixture(t);
  const pending = f.session.connect(true);
  f.session.close();
  await pending;
  assert.equal(f.cameras[0].readyState, "ended");
  assert.equal(f.state.phase, "idle");
  assert.deepEqual(f.calls, []);
});

test("a temporary pause cannot turn into permission loss or override an explicit stop", async t => {
  const f = fixture(t);
  await f.pair(true);
  const camera = f.cameras[0];
  f.receive("algo");
  await settle();
  const first = f.replacements.at(-1);
  f.session.setVisible(false);
  await settle();
  assert.equal(first.readyState, "ended");
  assert.equal(camera.readyState, "live");
  assert.equal(camera.enabled, false);
  assert.equal(f.messages.at(-1), "paused");
  f.session.setVisible(true);
  await settle();
  assert.equal(camera.enabled, true);
  assert.equal(f.state.live, true);
  camera.muted = true;
  camera.onmute();
  await settle();
  assert.equal(f.state.live, false);
  f.receive("relay");
  camera.muted = false;
  camera.onunmute();
  await settle();
  assert.equal(f.messages.at(-1), "standby");
  f.session.stopCamera();
  f.session.setVisible(false);
  f.session.setVisible(true);
  f.receive("algo");
  f.receive("retry");
  await settle();
  assert.equal(f.state.stream, null);
  assert.equal(f.cameras.length, 1);
  assert.equal(f.messages.at(-1), "off");
});

test("sender errors are recoverable from the display without reopening the camera", async t => {
  const f = fixture(t);
  await f.pair(true);
  const replace = f.video.sender.replaceTrack;
  f.video.sender.replaceTrack = async () => { throw new Error("failed"); };
  f.receive("algo");
  await settle();
  assert.equal(f.state.phase, "connected");
  assert.equal(f.messages.at(-1), "retry");
  f.video.sender.replaceTrack = replace;
  f.receive("retry");
  await settle();
  assert.equal(f.state.live, true);
  assert.equal(f.cameras.length, 1);
  assert.equal(f.messages.at(-1), "live");
});

test("brief network interruptions release only the outgoing track and keep the original pairing", async t => {
  t.mock.timers.enable({ apis: ["setTimeout"] });
  const f = fixture(t);
  await f.pair(true);
  f.receive("algo");
  await settle();
  const first = f.replacements.at(-1);
  f.peer.connectionState = "disconnected";
  f.peer.onconnectionstatechange();
  assert.equal(f.state.reconnecting, true);
  assert.equal(first.readyState, "ended");
  t.mock.timers.tick(8000);
  f.peer.connectionState = "connected";
  f.peer.onconnectionstatechange();
  await settle();
  t.mock.timers.tick(16000);
  assert.equal(f.state.live, true);
  assert.equal(f.state.reconnecting, false);
  assert.equal(f.cameras.length, 1);
  assert.equal(f.cameras[0].readyState, "live");
  f.peer.connectionState = "disconnected";
  f.peer.onconnectionstatechange();
  t.mock.timers.tick(16000);
  assert.equal(f.state.phase, "idle");
  assert.equal(f.cameras[0].readyState, "ended");
});

test("permanent connection loss stops the camera and the sender", async t => {
  for (const cause of ["peer", "ice", "channel"]) {
    const f = fixture(t);
    await f.pair(true);
    f.receive("algo");
    await settle();
    const sent = f.replacements.at(-1);
    if (cause === "peer") {
      f.peer.connectionState = "failed";
      f.peer.onconnectionstatechange();
    } else if (cause === "ice") {
      f.peer.iceConnectionState = "failed";
      f.peer.oniceconnectionstatechange();
    } else f.channel.onclose();
    assert.equal(f.state.phase, "idle");
    assert.equal(sent.readyState, "ended");
    assert.equal(f.cameras[0].readyState, "ended");
    assert.equal(f.peer.closed, true);
  }
});
