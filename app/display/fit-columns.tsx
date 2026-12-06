"use client";

import { useLayoutEffect, useRef } from "react";
import type { ReactNode } from "react";

export default function FitColumns({ children, contentKey }: {
  children: ReactNode;
  contentKey: string;
}) {
  const frameRef = useRef<HTMLDivElement>(null);
  const contentRef = useRef<HTMLDivElement>(null);

  useLayoutEffect(() => {
    const frame = frameRef.current;
    const content = contentRef.current;
    if (!frame || !content) return;
    let animation = 0;
    let disposed = false;

    function fit() {
      if (!frame || !content || disposed || !frame.clientWidth || !frame.clientHeight) return;
      const width = frame.clientWidth;
      const height = frame.clientHeight;
      function fits(size: number) {
        if (!content) return false;
        content.style.fontSize = `${size}px`;
        return content.scrollWidth <= width && content.scrollHeight <= height;
      }
      const maxSize = 18;
      if (fits(maxSize)) return;

      let min = 0.05;
      let max = maxSize;
      for (let pass = 0; pass < 13; pass++) {
        const size = (min + max) / 2;
        if (fits(size)) min = size;
        else max = size;
      }
      content.style.fontSize = `${Math.floor(min * 1000) / 1000}px`;
    }

    function schedule() {
      if (disposed) return;
      cancelAnimationFrame(animation);
      animation = requestAnimationFrame(fit);
    }

    const observer = new ResizeObserver(schedule);
    observer.observe(frame);
    void document.fonts.ready.then(schedule);
    fit();
    return () => {
      disposed = true;
      cancelAnimationFrame(animation);
      observer.disconnect();
    };
  }, [contentKey]);

  return (
    <div className="display-fit-frame" ref={frameRef}>
      <div className="display-fit-content" ref={contentRef}>
        {children}
      </div>
    </div>
  );
}
