"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import { z } from "zod";
import type { Background } from "./background/vault";

const device = z.object({
  id: z.string(), kind: z.enum(["mic", "output"]), name: z.string(), default: z.boolean(),
});
const incoming = z.discriminatedUnion("type", [
  z.object({ type: z.literal("ready"), devices: z.array(device), outputs: z.array(device) }),
  z.object({ type: z.literal("recording") }),
  z.object({ type: z.literal("recorded"), seconds: z.number(), peak: z.number() }),
  z.object({ type: z.literal("calibrating"), backend: z.string() }),
  z.object({ type: z.literal("playing") }),
  z.object({ type: z.literal("measured"), noise: z.number(), signal: z.number(), peak: z.number() }),
  z.object({ type: z.literal("sharing"), code: z.string(), paired: z.boolean() }),
  z.object({ type: z.literal("loading") }),
  z.object({ type: z.literal("listening"), backend: z.enum(["CUDA", "CPU"]) }),
  z.object({ type: z.literal("level"), value: z.number().min(0).max(1) }),
  z.object({ type: z.literal("partial"), text: z.string() }),
  z.object({ type: z.literal("transcript"), id: z.number().int(), text: z.string(), question: z.boolean() }),
  z.object({ type: z.literal("answer"), id: z.number().int(), text: z.string(),
    source: z.enum(["model", "card"]), done: z.boolean() }),
  z.object({ type: z.literal("error"), message: z.string(), id: z.number().int().optional() }),
  z.object({ type: z.literal("stopped") }),
]);

export type Device = z.infer<typeof device>;
export type Turn = {
  id: number; text: string; question: boolean; answer: string;
  source: "model" | "card" | ""; pending: boolean;
};
type Session = {
  connection: "connecting" | "ready" | "offline" | "unsupported";
  phase: "idle" | "loading" | "listening" | "stopping" | "recording" | "calibrating" | "playing" | "analyzing";
  outputs: Device[];
  recording: { seconds: number; peak: number } | null;
  metrics: { noise: number; signal: number; peak: number } | null;
  sharing: { code: string; paired: boolean } | null;
  devices: Device[]; turns: Turn[]; backend: string; level: number; partial: string; error: string;
};
const initial: Session = {
  outputs: [], recording: null, metrics: null, sharing: null,
  connection: "connecting", phase: "idle", devices: [], turns: [],
  backend: "", level: 0, partial: "", error: "",
};

function stopped(s: Session): Session {
  return { ...s, phase: "idle", level: 0, partial: "",
    turns: s.turns.map(t => t.pending ? { ...t, pending: false } : t) };
}

function receive(s: Session, msg: z.infer<typeof incoming>): Session {
  switch (msg.type) {
    case "ready": return { ...s, connection: "ready", devices: msg.devices, outputs: msg.outputs, error: "" };
    case "sharing": return { ...s, sharing: msg.code ? msg : null };
    case "recording": return { ...s, phase: "recording", recording: null, metrics: null, turns: [], error: "" };
    case "recorded": return { ...s, recording: msg };
    case "calibrating": return { ...s, phase: "calibrating", backend: msg.backend };
    case "playing": return { ...s, phase: "playing" };
    case "measured": return { ...s, phase: "analyzing", level: 0, metrics: msg };
    case "loading": return { ...s, phase: s.phase === "stopping" ? "stopping" : "loading",
      backend: "", turns: [], partial: "", level: 0, error: "" };
    case "listening": return { ...s, phase: s.phase === "stopping" ? "stopping" : "listening", backend: msg.backend };
    case "level": return { ...s, level: msg.value };
    case "partial": return { ...s, partial: msg.text };
    case "transcript": {
      const turn: Turn = { id: msg.id, text: msg.text, question: msg.question,
        answer: "", source: "", pending: msg.question };
      return { ...s, partial: "", turns: [...s.turns.slice(-79), turn] };
    }
    case "answer":
      return { ...s, turns: s.turns.map(t => t.id !== msg.id ? t :
        { ...t, question: true, answer: msg.text, source: msg.source, pending: !msg.done }) };
    case "error": return { ...s, error: msg.message,
      turns: s.turns.map(t => t.id === msg.id ? { ...t, pending: false } : t) };
    case "stopped": return stopped(s);
  }
}

export function useRelay(background?: Background) {
  const [state, setState] = useState(initial);
  const socket = useRef<WebSocket | null>(null);

  function connect() {
    if (socket.current) return;
    if (!["http://127.0.0.1:5173", "http://localhost:5173"].includes(window.location.origin)
      || typeof WebSocket === "undefined") {
      setState(s => ({ ...s, connection: "unsupported" }));
      return;
    }
    setState(s => ({ ...s, connection: "connecting", error: "" }));
    let ws: WebSocket;
    try {
      ws = new WebSocket("ws://127.0.0.1:8766/relay");
    } catch {
      setState(s => ({ ...stopped(s), connection: "offline", error: "无法连接本机 Relay 服务。" }));
      return;
    }
    socket.current = ws;
    const timeout = window.setTimeout(() => disconnect("本机 Relay 服务未响应。"), 15000);
    function disconnect(error: string) {
      window.clearTimeout(timeout);
      if (socket.current !== ws) return;
      socket.current = null;
      ws.close();
      setState(s => ({ ...stopped(s), connection: "offline", recording: null, sharing: null, error }));
    }
    ws.onclose = ws.onerror = () => disconnect("与本机 Relay 服务的连接已断开，请重新连接。");
    ws.onmessage = event => {
      if (socket.current !== ws) return;
      try {
        const msg = incoming.parse(JSON.parse(event.data));
        if (msg.type === "ready") window.clearTimeout(timeout);
        setState(s => receive(s, msg));
      } catch {
        disconnect("本机 Relay 服务的消息格式不正确，请检查版本。");
      }
    };
  }

  useEffect(() => {
    // Close the capture session on navigation, including back/forward cache entry.
    const timer = window.setTimeout(connect, 0);
    const close = () => {
      window.clearTimeout(timer);
      const ws = socket.current;
      socket.current = null;
      ws?.close();
    };
    const hide = () => {
      close();
      setState({ ...initial, connection: "offline" });
    };
    const show = (event: PageTransitionEvent) => { if (event.persisted) connect(); };
    window.addEventListener("pagehide", hide);
    window.addEventListener("pageshow", show);
    return () => {
      window.removeEventListener("pagehide", hide);
      window.removeEventListener("pageshow", show);
      close();
    };
  }, []);

  const send = useCallback((command: object) => {
    const ws = socket.current;
    if (!ws || ws.readyState !== WebSocket.OPEN) return false;
    try {
      ws.send(JSON.stringify(command));
      return true;
    } catch {
      ws.close();
      return false;
    }
  }, []);

  function start(device: string, listen: "auto" | "en" | "zh", language: "en" | "zh") {
    if (state.connection !== "ready" || state.phase !== "idle") return;
    if (send({ type: "start", device, listen, language, background })) {
      setState(s => ({ ...s, phase: "loading", error: "" }));
    }
  }
  function record(device: string) {
    if (state.phase === "idle" && send({ type: "record", device })) {
      setState(s => ({ ...s, phase: "loading", recording: null, metrics: null, turns: [], error: "" }));
    }
  }
  function test(device: string, listen: "auto" | "en" | "zh", language: "en" | "zh") {
    if (state.recording && state.phase === "idle" && send({ type: "test", device, listen, language, background })) {
      setState(s => ({ ...s, phase: "loading", error: "", metrics: null }));
    }
  }
  function stop() {
    if (state.phase !== "idle" && state.phase !== "stopping") {
      if (send({ type: "stop" })) setState(s => ({ ...s, phase: "stopping" }));
    }
  }
  function refresh() {
    if (!socket.current) connect();
    else send({ type: "devices" });
  }
  function ask(id: number) {
    if (state.phase !== "listening" || !state.turns.some(t => t.id === id && !t.pending)) return;
    if (send({ type: "ask", id })) {
      setState(s => ({ ...s, error: "", turns: s.turns.map(t => t.id === id ? { ...t, pending: true } : t) }));
    }
  }
  function clear() {
    if (state.phase !== "idle") return;
    send({ type: "clear" });
    setState(s => ({ ...s, turns: [], partial: "", error: "", metrics: null, recording: null }));
  }
  function forget() {
    // Also end the backend session and any read-only mirror of personal answers.
    const ws = socket.current;
    socket.current = null;
    ws?.close();
    setState(initial);
    connect();
  }
  return { ...state, personalized: !!background, start, stop, refresh, ask, clear, record, test, forget,
    finishRecording: () => send({ type: "finish" }),
    share: (enabled: boolean) => send({ type: enabled ? "share" : "unshare" }),
    publish: useCallback((snapshot: object) => send({ type: "snapshot", snapshot }), [send]),
  };
}
