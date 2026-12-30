import type { Metadata } from "next";
import Capture from "./capture";

export const metadata: Metadata = {
  title: "Relay 收录端 · 模拟面试",
  description: "使用展示端的六位配对码连接摄像头，在算法题练习时传送题目画面。",
};

export default function CapturePage() {
  return <Capture />;
}
