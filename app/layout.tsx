import type { Metadata, Viewport } from "next";
import "./globals.css";

export const metadata: Metadata = {
  title: "面试练习 · Algo Solver 与 Relay",
  icons: { icon: "/favicon.svg" },
  description: "用 Algo Solver 拍照解题，或用 Relay 练习英文面试对话。",
};

export const viewport: Viewport = { viewportFit: "cover" };

export default function RootLayout({
  children,
}: Readonly<{
  children: React.ReactNode;
}>) {
  return (
    <html lang="zh-CN">
      <body>{children}</body>
    </html>
  );
}
