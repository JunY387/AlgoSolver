import { createPeer, gatherSdp, pairRequest } from "./peer";

type Room = { code: string; token: string; expiresAt: number };
type Camera = "standby" | "live" | "off" | "paused" | "retry" | "reconnecting";
export type PairState =
  | { phase: "idle"; error?: string }
  | { phase: "preparing" | "connecting" }
  | { phase: "waiting"; code: string; expiresAt: number }
  | { phase: "paired"; camera: Camera; stream: MediaStream | null };

const lost = "收录端已断开。重新配对即可继续，当前练习仍然保留。";
const timeout = "设备直连超时，请确认两端在同一局域网并允许设备互访，再重新配对。";

// Each attempt owns one peer, signaling token, timer and abort signal. Closing
// an old attempt must never change the UI or stream belonging to a later one.
export function connectDisplay(origin: string, update: (state: PairState) => void) {
  const abort = new AbortController();
  const signal = abort.signal;
  let room: Room | undefined;
  let peer: RTCPeerConnection | undefined;
  let channel: RTCDataChannel | undefined;
  let timer: ReturnType<typeof setTimeout> | undefined;
  let reconnectTimer: ReturnType<typeof setTimeout> | undefined;
  let incoming: MediaStream | null = null;
  let camera: Camera = "off";
  let solving = false;

  function eraseRoom() {
    if (!room) return;
    const { code, token } = room;
    room = undefined;
    void pairRequest("close", { code, token }, undefined, origin).catch(() => {});
  }

  function close(error?: string) {
    if (signal.aborted) return;
    abort.abort();
    clearTimeout(timer);
    clearTimeout(reconnectTimer);
    eraseRoom();
    try {
      if (channel?.readyState === "open") channel.send("bye");
    } catch { /* The other device may have already closed. */ }
    channel?.close();
    incoming?.getTracks().forEach(track => track.stop());
    peer?.close();
    update({ phase: "idle", error });
  }

  function publish() {
    if (signal.aborted || channel?.readyState !== "open") return;
    const interrupted = reconnectTimer !== undefined;
    const live = !interrupted && solving && camera === "live";
    incoming?.getTracks().forEach(track => { track.enabled = live; });
    update({ phase: "paired", camera: interrupted ? "reconnecting" : camera,
      stream: live ? incoming : null });
  }

  function retryVideo() {
    if (!solving || camera !== "retry" || channel?.readyState !== "open" || signal.aborted) return;
    try { channel.send("retry"); }
    catch { close(lost); }
  }

  function setMode(algo: boolean) {
    solving = algo;
    if (channel?.readyState !== "open" || signal.aborted) return;
    // On return, detach from the solver synchronously, even if the remote
    // camera takes a moment to acknowledge replaceTrack(null).
    if (!algo && (camera === "live" || camera === "retry")) camera = "standby";
    publish();
    try { channel.send(algo ? "algo" : "relay"); }
    catch { close(lost); }
  }

  function fail(reason: unknown) {
    close(reason instanceof Error && !(reason instanceof DOMException) ? reason.message : timeout);
  }

  async function poll() {
    if (!room || signal.aborted) return;
    const { code, token } = room;
    const { answer } = await pairRequest<{ answer: string | null }>("poll", { code, token }, signal, origin);
    if (signal.aborted) return;
    if (!answer) {
      timer = setTimeout(() => void poll().catch(fail), 1500);
      return;
    }
    update({ phase: "connecting" });
    timer = setTimeout(() => close(timeout), 20000);
    await peer!.setRemoteDescription({ type: "answer", sdp: answer });
  }

  async function start() {
    update({ phase: "preparing" });
    peer = createPeer();
    peer.addTransceiver("video", { direction: "recvonly" });
    peer.ontrack = ({ track }) => {
      if (signal.aborted || track.kind !== "video") return track.stop();
      track.enabled = false;
      incoming = new MediaStream([track]);
      track.onended = () => close(lost);
      publish();
    };
    peer.onconnectionstatechange = peer.oniceconnectionstatechange = () => {
      if (!peer || signal.aborted) return;
      const states = [peer.connectionState, peer.iceConnectionState];
      if (states.some(s => s === "failed" || s === "closed")) return close(lost);
      if (channel?.readyState !== "open") return;
      if (states.includes("disconnected")) {
        if (reconnectTimer !== undefined) return;
        reconnectTimer = setTimeout(() => close(lost), 15000);
        publish();
      } else if (reconnectTimer !== undefined && states.some(s => s === "connected" || s === "completed")) {
        clearTimeout(reconnectTimer);
        reconnectTimer = undefined;
        setMode(solving);
      }
    };
    channel = peer.createDataChannel("relay");
    channel.onopen = () => {
      clearTimeout(timer);
      eraseRoom();
      setMode(solving);
    };
    channel.onclose = channel.onerror = () => close(lost);
    channel.onmessage = ({ data }) => {
      if (data === "bye") return close(lost);
      if (data === "off" || data === "standby" || data === "live" || data === "paused" || data === "retry") {
        camera = (data === "live" || data === "retry") && !solving ? "standby" : data;
        publish();
      }
    };
    const offer = await gatherSdp(peer, await peer.createOffer());
    if (signal.aborted) return;
    room = await pairRequest<Room>("create", { offer }, signal, origin);
    if (signal.aborted) return eraseRoom();
    update({ phase: "waiting", code: room.code, expiresAt: room.expiresAt });
    timer = setTimeout(() => void poll().catch(fail), 1000);
  }

  void start().catch(fail);
  return { setMode, retryVideo, close };
}
