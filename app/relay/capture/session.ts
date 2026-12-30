import type * as pairing from "../pair/peer";

type Services = Pick<typeof pairing, "createPeer" | "gatherSdp" | "pairRequest"> & {
  getCamera: () => Promise<MediaStream>;
};

export type CaptureState = {
  phase: "idle" | "pairing" | "connected";
  stream: MediaStream | null;
  opening: boolean;
  paused: boolean;
  reconnecting: boolean;
  algo: boolean;
  live: boolean;
  message: string;
};

export const initial: CaptureState = {
  phase: "idle", stream: null, opening: false, paused: false, reconnecting: false,
  algo: false, live: false, message: "",
};

const disconnected = "与展示端的连接已断开。请在展示端重新生成配对码。";

export function createCaptureSession(
  code: string,
  { createPeer, gatherSdp, pairRequest, getCamera }: Services,
  render: (state: CaptureState) => void,
) {
  const abort = new AbortController();
  const { signal } = abort;
  let state = initial;
  let peer: RTCPeerConnection | undefined;
  let sender: RTCRtpSender | undefined;
  let channel: RTCDataChannel | undefined;
  let token = "";
  let timer: ReturnType<typeof setTimeout> | undefined;
  let reconnectTimer: ReturnType<typeof setTimeout> | undefined;
  let visible = true;
  let cameraRequest = 0;
  let outgoing: MediaStreamTrack | null = null;
  let revision = 0;

  function update(change: Partial<CaptureState>) {
    if (signal.aborted) return;
    state = { ...state, ...change };
    render(state);
  }

  function close(message = "") {
    if (signal.aborted) return;
    abort.abort();
    clearTimeout(timer);
    clearTimeout(reconnectTimer);
    outgoing?.stop();
    state.stream?.getTracks().forEach(track => track.stop());
    if (channel?.readyState === "open") {
      try { channel.send("bye"); } catch { /* The transport is already down. */ }
    }
    channel?.close();
    peer?.close();
    if (token && state.phase !== "connected") void pairRequest("close", { code, token }).catch(() => {});
    render({ ...initial, message });
  }

  function report() {
    if (signal.aborted || state.reconnecting || channel?.readyState !== "open") return;
    try {
      channel.send(!state.stream ? "off" : state.paused ? "paused" : state.live ? "live" :
        state.algo && state.message ? "retry" : "standby");
    } catch {
      close(disconnected);
    }
  }

  async function syncVideo() {
    if (signal.aborted || state.phase !== "connected" || !sender) return;
    const version = ++revision;
    // Stop the outgoing clone synchronously even when an earlier replaceTrack
    // is still pending. The preview owns the original track across mode changes.
    outgoing?.stop();
    outgoing = null;
    try {
      if (state.algo && state.stream && !state.paused && !state.reconnecting) {
        outgoing = state.stream.getVideoTracks()[0].clone();
        outgoing.contentHint = "detail";
      }
      await sender.replaceTrack(outgoing);
      if (signal.aborted || version !== revision) return;
      update({ live: !!outgoing });
      report();
    } catch {
      if (signal.aborted || version !== revision) return;
      // A sender failure must not revoke the preview or consume another code.
      outgoing?.stop();
      outgoing = null;
      update({ live: false, message: state.algo && state.stream && !state.paused
        ? "画面传送中断。相机仍已开启，可在展示端重试。" : state.message });
      report();
    }
  }

  function updateAvailability() {
    const track = state.stream?.getVideoTracks()[0];
    if (signal.aborted || !track) return;
    // Do not discard the user's authorized track on a temporary interruption.
    // When the capture page is hidden, disable the local camera and stop sending.
    track.enabled = visible;
    const paused = !visible || !!track.muted;
    if (paused === state.paused) return;
    update({ paused, live: false, message: "" });
    void syncVideo();
  }

  function setVisible(next: boolean) {
    visible = next;
    updateAvailability();
  }

  function stopCamera(message = "") {
    if (signal.aborted || (!state.opening && !state.stream)) return;
    ++cameraRequest;
    state.stream?.getTracks().forEach(track => track.stop());
    update({ stream: null, opening: false, paused: false, live: false, message });
    void syncVideo();
  }

  async function openCamera() {
    if (signal.aborted || state.opening || state.stream) return;
    const request = ++cameraRequest;
    update({ opening: true, message: "" });
    try {
      const stream = await getCamera();
      const track = stream.getVideoTracks()[0];
      if (signal.aborted || request !== cameraRequest || !track || track.readyState !== "live") {
        stream.getTracks().forEach(t => t.stop());
        if (!signal.aborted && request === cameraRequest) stopCamera("摄像头不可用，请重新开启。");
        return;
      }
      track.onended = () => {
        if (state.stream === stream) stopCamera("设备已停止摄像头。请检查摄像头权限后重新开启。");
      };
      track.onmute = track.onunmute = () => {
        if (state.stream === stream) updateAvailability();
      };
      track.enabled = visible;
      update({ stream, opening: false, paused: !visible || !!track.muted });
      void syncVideo();
    } catch (error) {
      if (request !== cameraRequest) return;
      const message = error instanceof Error ? error.message : "无法开启摄像头，请检查权限。";
      update({ opening: false, message });
    }
  }

  function attach(control: RTCDataChannel) {
    if (signal.aborted || control.label !== "relay" || channel) {
      control.close();
      return;
    }
    channel = control;
    control.onclose = control.onerror = () => close(disconnected);
    control.onmessage = ({ data }) => {
      if (data === "bye") return close("展示端已结束配对。");
      if (data === "retry" && state.stream && state.algo && !state.live && !state.paused && state.message) {
        update({ message: "" });
        void syncVideo();
        return;
      }
      if (data !== "algo" && data !== "relay") return;
      if (state.algo === (data === "algo")) return;
      update({ algo: data === "algo", live: false, message: state.stream ? "" : state.message });
      void syncVideo();
    };
    function connected() {
      if (signal.aborted || state.phase === "connected") return;
      clearTimeout(timer);
      token = "";
      update({ phase: "connected" });
      if (state.algo) void syncVideo();
      else report();
    }
    control.onopen = connected;
    if (control.readyState === "open") connected();
  }

  async function connect(withCamera: boolean) {
    if (signal.aborted || state.phase !== "idle") return;
    update({ phase: "pairing" });
    try {
      // Check local permission first so a denied request does not consume the code.
      if (withCamera) {
        await openCamera();
        if (!state.stream) return close(state.message);
      }
      if (signal.aborted) return;
      timer = setTimeout(() => close("配对超时。请连接同一网络，在展示端重新生成配对码。"), 35_000);
      const pc = peer = createPeer();
      pc.ondatachannel = ({ channel }) => attach(channel);
      pc.onconnectionstatechange = pc.oniceconnectionstatechange = () => {
        if (signal.aborted) return;
        const states = [pc.connectionState, pc.iceConnectionState];
        if (states.some(s => s === "closed" || s === "failed")) return close(disconnected);
        if (state.phase !== "connected") return;
        if (states.includes("disconnected")) {
          if (state.reconnecting) return;
          reconnectTimer = setTimeout(() => close(disconnected), 15000);
          update({ reconnecting: true, live: false });
          void syncVideo();
        } else if (state.reconnecting && states.some(s => s === "connected" || s === "completed")) {
          clearTimeout(reconnectTimer);
          update({ reconnecting: false });
          void syncVideo();
        }
      };
      const joined = await pairRequest<{ offer: string; token: string }>("join", { code }, signal);
      if (signal.aborted) return;
      token = joined.token;
      await pc.setRemoteDescription({ type: "offer", sdp: joined.offer });
      const video = pc.getTransceivers().find(t => t.receiver.track.kind === "video");
      if (!video) return close("展示端未请求视频，请重新配对。");
      video.direction = "sendonly";
      sender = video.sender;
      const answer = await gatherSdp(pc, await pc.createAnswer());
      if (!signal.aborted) await pairRequest("answer", { code, token, answer }, signal);
    } catch (error) {
      if (channel?.readyState === "open") return;
      close(error instanceof Error && error.name === "Error" ? error.message : "无法建立连接，请重新配对。");
    }
  }

  return { connect, openCamera, stopCamera, setVisible, close };
}
