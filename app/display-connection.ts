import type { DisplayUpdate } from "./display-snapshot";

type Method = "GET" | "POST" | "PUT" | "PATCH" | "DELETE";

export class DisplayConnectionError extends Error {
  constructor(message: string, readonly status: number) { super(message); }
}

type DisplayOptions = {
  token?: string;
  body?: unknown;
  signal?: AbortSignal;
};

async function fetchDisplay(method: Method, options: DisplayOptions, etag?: string) {
  const headers = new Headers();
  if (etag) headers.set("If-None-Match", etag);
  if (options.token) headers.set("Authorization", "Bearer " + options.token);
  if (options.body !== undefined) headers.set("Content-Type", "application/json");
  let response: Response;
  try {
    response = await fetch("/api/display", {
      method, headers, signal: options.signal, cache: "no-store",
      body: options.body === undefined ? undefined : JSON.stringify(options.body),
    });
  } catch (error) {
    if (options.signal?.aborted) throw error;
    throw new DisplayConnectionError("无法连接展示服务，网络恢复后会再试。", 503);
  }
  return response;
}

async function displayJson<T>(response: Response): Promise<T> {
  const result = await response.json().catch(() => null);
  if (!response.ok) {
    const message = result && typeof result === "object" && "error" in result && typeof result.error === "string"
      ? result.error : "展示连接暂时不可用，请重试。";
    throw new DisplayConnectionError(message, response.status);
  }
  return result as T;
}

export async function requestDisplay<T>(method: Method, options: DisplayOptions = {}): Promise<T> {
  return displayJson<T>(await fetchDisplay(method, options));
}

export function observeDisplay(token: string, onUpdate: (state: DisplayUpdate) => void,
  onError: (error: unknown) => boolean, interval = 950) {
  const controller = new AbortController();
  let timer: number | undefined;
  let etag: string | undefined;

  async function read() {
    try {
      const response = await fetchDisplay("GET", { token, signal: controller.signal }, etag);
      if (response.status !== 304) {
        const state = await displayJson<DisplayUpdate>(response);
        if (controller.signal.aborted) return;
        onUpdate(state);
        etag = response.headers.get("etag") ?? undefined;
      }
    } catch (error) {
      if (controller.signal.aborted || !onError(error)) return;
    }
    if (!controller.signal.aborted) timer = window.setTimeout(() => void read(), interval);
  }

  void read();
  return () => {
    controller.abort();
    window.clearTimeout(timer);
  };
}
