import assert from "node:assert/strict";
import test from "node:test";
import { fileURLToPath } from "node:url";
import { setImmediate as tick } from "node:timers/promises";
import { buildSync } from "esbuild";

const { outputFiles } = buildSync({
  entryPoints: [fileURLToPath(new URL("../app/relay/pair/display.ts", import.meta.url))],
  bundle: true, format: "cjs", write: false,
});
const load = new Function("module", "fetch", "RTCPeerConnection", "MediaStream", "setTimeout", "clearTimeout",
  outputFiles[0].text);

async function setup(t, delay) {
  const actions = [], messages = [];
  const channel = {
    readyState: "connecting", close() { this.readyState = "closed"; },
    send(data) { messages.push(data); },
  };
  const track = { kind: "video", enabled: true, stop() { this.stopped = true; } };
  const room = { code: "012345", token: "a".repeat(64), expiresAt: Date.now() + 300000 };
  let state, callback;
  class Peer {
    iceGatheringState = "complete";
    addTransceiver(kind, options) {
      assert.equal(kind, "video");
      assert.equal(options.direction, "recvonly");
    }
    createDataChannel(name) { assert.equal(name, "relay"); return channel; }
    createOffer() { return { type: "offer", sdp: "v=0\r\na=candidate:test\r\n" }; }
    setLocalDescription(d) { this.localDescription = d; }
    setRemoteDescription(d) {
      assert.deepEqual(d, { type: "answer", sdp: "answer" });
      this.ontrack({ track });
      channel.readyState = "open";
      channel.onopen();
    }
    close() { this.closed = true; }
  }
  async function request(url, options) {
    assert.equal(url, "https://relay.example.test/api/relay-pair");
    assert.equal(options.credentials, "omit");
    const data = JSON.parse(options.body);
    actions.push(data.action);
    if (data.action === "create") return Response.json(room);
    assert.equal(data.token, room.token);
    if (data.action === "poll") {
      if (delay) await delay;
      return Response.json({ answer: "answer" });
    }
    assert.equal(data.action, "close");
    return Response.json({ ok: true });
  }
  const bundle = {};
  const peer = new Peer();
  load(bundle, request, function createPeer() { return peer; }, class { getTracks() { return [track]; } },
    fn => { callback = fn; return 1; }, () => { callback = null; });
  const link = bundle.exports.connectDisplay("https://relay.example.test", next => { state = next; });
  t.after(() => link.close());
  await tick();
  assert.deepEqual(state, { phase: "waiting", code: room.code, expiresAt: room.expiresAt });
  return { link, peer, track, actions, messages, get state() { return state; },
    async poll() { callback(); await tick(); }, receive(data) { channel.onmessage({ data }); } };
}

test("only the active solver receives video, even if a late live message arrives during standby", async t => {
  const f = await setup(t);
  await f.poll();
  assert.deepEqual(f.actions, ["create", "poll", "close"]);
  assert.deepEqual(f.messages, ["relay"]);
  f.receive("standby");
  for (let i = 0; i < 2; ++i) {
    assert.equal(f.state.stream, null);
    f.link.setMode(true);
    assert.equal(f.track.enabled, false);
    f.receive("live");
    assert.equal(f.state.stream.getTracks()[0], f.track);
    assert.equal(f.track.enabled, true);
    f.link.setMode(false);
    assert.equal(f.track.enabled, false);
    f.receive("live");
    assert.equal(f.state.camera, "standby");
    assert.equal(f.state.stream, null);
  }
  assert.deepEqual(f.messages, ["relay", "algo", "relay", "algo", "relay"]);
  f.receive("bye");
  assert.equal(f.state.phase, "idle");
  assert.ok(f.peer.closed && f.track.stopped);
});

test("a mode selected before pairing is sent on open, and loss of connection disables the solver feed", async t => {
  const f = await setup(t);
  f.link.setMode(true);
  await f.poll();
  assert.deepEqual(f.messages, ["algo"]);
  f.receive("live");
  assert.ok(f.state.stream);
  f.peer.connectionState = "disconnected";
  f.peer.onconnectionstatechange();
  assert.equal(f.state.camera, "reconnecting");
  assert.equal(f.state.stream, null);
  assert.equal(f.track.enabled, false);
  f.link.setMode(false);
  f.peer.connectionState = "connected";
  f.peer.onconnectionstatechange();
  assert.equal(f.state.phase, "paired");
  assert.equal(f.state.stream, null);
  assert.equal(f.messages.at(-1), "relay");
  f.peer.connectionState = "failed";
  f.peer.onconnectionstatechange();
  assert.equal(f.state.phase, "idle");
  assert.ok(f.track.stopped);
});

test("a retry is only sent for a failed video sender during Algo Solver", async t => {
  const f = await setup(t);
  await f.poll();
  f.link.setMode(true);
  f.receive("off");
  f.link.retryVideo();
  f.receive("paused");
  f.link.retryVideo();
  assert.equal(f.state.camera, "paused");
  f.receive("retry");
  f.link.retryVideo();
  f.link.setMode(false);
  f.receive("retry");
  f.link.retryVideo();
  assert.deepEqual(f.messages, ["relay", "algo", "retry", "relay"]);
});

test("a canceled code cannot reconnect through a late poll", async t => {
  const late = Promise.withResolvers();
  const f = await setup(t, late.promise);
  await f.poll();
  f.link.close();
  late.resolve();
  await tick();
  assert.equal(f.state.phase, "idle");
  assert.deepEqual(f.actions, ["create", "poll", "close"]);
  assert.deepEqual(f.messages, []);
});
