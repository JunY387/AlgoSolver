// The endpoints share a network. No external STUN or media relay is required.
export function createPeer() {
  if (typeof RTCPeerConnection === "undefined") {
    throw new Error("当前浏览器不支持设备直连，请使用新版 Chrome、Edge 或 Safari。");
  }
  return new RTCPeerConnection({ iceServers: [] });
}

// Exchange a single SDP per device, including host candidates, then discard the room.
export async function gatherSdp(peer: RTCPeerConnection, description: RTCSessionDescriptionInit) {
  await peer.setLocalDescription(description);
  if (peer.iceGatheringState !== "complete") {
    await new Promise<void>((resolve, reject) => {
      const timer = setTimeout(finish, 6000);
      function finish() {
        clearTimeout(timer);
        peer.removeEventListener("icegatheringstatechange", check);
        peer.removeEventListener("signalingstatechange", check);
        if (peer.signalingState === "closed") reject(new Error("配对已取消。"));
        else resolve();
      }
      function check() {
        if (peer.iceGatheringState === "complete" || peer.signalingState === "closed") finish();
      }
      peer.addEventListener("icegatheringstatechange", check);
      peer.addEventListener("signalingstatechange", check);
      check();
    });
  }
  const sdp = peer.localDescription?.sdp;
  if (!sdp || !/^a=candidate:/m.test(sdp)) {
    throw new Error("找不到可用的网络地址，请检查局域网权限后重试。");
  }
  return sdp;
}

export async function pairRequest<T>(action: string, body: Record<string, string>, signal?: AbortSignal, origin = ""): Promise<T> {
  const timeout = AbortSignal.timeout(10000);
  let response: Response;
  try {
    response = await fetch(origin + "/api/relay-pair", {
      method: "POST", body: JSON.stringify({ action, ...body }),
      headers: { "Content-Type": "application/json" }, cache: "no-store",
      credentials: "omit", redirect: "error", referrerPolicy: "strict-origin",
      keepalive: action === "close", signal: signal ? AbortSignal.any([signal, timeout]) : timeout,
    });
  } catch {
    throw new Error("无法连接配对服务，请检查网络和两端使用的站点。");
  }
  const result = await response.json().catch(() => null);
  if (!result || !response.ok) {
    const message = result && typeof result === "object" && "error" in result && result.error;
    throw new Error(typeof message === "string" ? message : "此站点尚未提供 Relay 配对服务。");
  }
  return result as T;
}
