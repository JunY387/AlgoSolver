import type { Metadata } from "next";
import Workspace from "../workspace";

export const metadata: Metadata = {
  title: "麦克风灵敏度测试 · Relay",
  description: "录制一个问题，通过电脑扬声器外放，再用同一支麦克风收音并检查转写和回答。",
};

export default function TestPage() {
  return <Workspace testing />;
}
