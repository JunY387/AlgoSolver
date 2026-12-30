"use client";

import { useLayoutEffect, useRef, useState } from "react";
import { bindCamera } from "./camera";
import s from "../room.module.css";

type Props = { stream: MediaStream | null; onBack: () => void };

// Keep routing, controls, storage, model calls and history inside the actual
// Algo Solver page. Only the paired video source belongs to Relay.
export default function SolverFrame({ stream, onBack }: Props) {
  const binding = useRef<ReturnType<typeof bindCamera> | null>(null);
  const [error, setError] = useState("");

  useLayoutEffect(() => {
    binding.current?.setStream(stream);
  }, [stream]);

  useLayoutEffect(() => () => {
    binding.current?.dispose();
    binding.current = null;
  }, []);

  function attach(frame: HTMLIFrameElement) {
    binding.current?.dispose();
    binding.current = null;
    const page = frame.contentDocument;
    if (!page || page.location.origin !== window.location.origin) {
      setError("无法加载本站 Algo Solver，请返回 Relay 后重试。");
      return;
    }
    if (page.location.pathname === "/") return onBack();
    if (page.location.pathname !== "/algo-solver") return;

    // A normal click on the app launcher should leave the embedded page,
    // without starting another Relay session inside this frame.
    page.addEventListener("click", event => {
      if (event.button || event.ctrlKey || event.metaKey || event.altKey || event.shiftKey) return;
      if ((event.target as Element)?.closest?.('a[href="/"]')) {
        event.preventDefault();
        onBack();
      }
    });

    try {
      const devices = frame.contentWindow?.navigator.mediaDevices;
      if (!devices) throw new Error();
      binding.current = bindCamera(devices);
      binding.current.setStream(stream);
      setError("");
    } catch {
      setError("当前浏览器无法接入配对画面。仍可使用 Algo Solver 的图片上传功能。");
    }
  }

  return <>
    {error && <p role="alert" className={s.error}>{error}</p>}
    <iframe title="Algo Solver" src="/algo-solver" onLoad={event => attach(event.currentTarget)}
      allow="camera 'none'; microphone 'none'; fullscreen 'none'" />
  </>;
}
