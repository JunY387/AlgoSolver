import { ArrowLeft } from "lucide-react";

export default function BackToHome({ className }: { className: string }) {
  // vinext 1.0.0-beta.5 fails during next/link navigation in the production Worker.
  return (
    // eslint-disable-next-line @next/next/no-html-link-for-pages
    <a href="/" className={className}>
      <ArrowLeft size={16} aria-hidden="true" />返回首页
    </a>
  );
}
