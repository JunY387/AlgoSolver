import type { Metadata } from "next";

export const metadata: Metadata = {
  title: "Algo Solver · 拍照解题",
  description: "识别算法题、单选题和多选题，查看解答和解析。",
};

export default function SolverLayout({ children }: { children: React.ReactNode }) {
  return children;
}
