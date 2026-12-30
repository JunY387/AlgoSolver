import { spawn } from "node:child_process";
import { existsSync } from "node:fs";
import { fileURLToPath } from "node:url";

export function startRelay() {
  const python = fileURLToPath(new URL("../../work/relay-windows/venv/Scripts/python.exe", import.meta.url));
  if (!existsSync(python)) {
    console.info("Relay live audio is optional. Run npm run relay:setup to install it.");
    return;
  }
  const child = spawn(python, ["-B", "-X", "utf8", fileURLToPath(new URL("server.py", import.meta.url)), "--parent"], {
    windowsHide: true, stdio: ["pipe", "inherit", "inherit"],
  });
  child.on("error", error => console.warn("Relay service unavailable:", error.message));
  child.on("exit", code => {
    if (code) console.warn("Relay stopped. Check the installation and port 8766.");
  });
  // The child watches stdin for EOF. It mustn't keep a failed dev server alive.
  child.stdin.unref();
  child.unref();
}
