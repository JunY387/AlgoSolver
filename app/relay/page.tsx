import type { Metadata } from "next";
import Workspace from "./workspace";

export const metadata: Metadata = {
  title: "Relay 展示端 · 模拟面试",
  description: "用本机麦克风收录外放语音，实时显示转写与模拟面试参考回答。",
};

export default function RelayPage() {
  return <Workspace />;
}
