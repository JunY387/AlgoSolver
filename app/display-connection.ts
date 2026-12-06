import type { DisplaySnapshot, DisplayUpdate } from "./display-snapshot";
import { beginRoomHistoryRead, readRoomCursor, reportRoomHistoryRetry, saveDisplayHistory, writeRoomCursor } from "./scan-history";

type Method = "GET" | "POST" | "PUT" | "PATCH" | "DELETE";

export class DisplayConnectionError extends Error {
  constructor(message: string, readonly status: number) { super(message); }
}

type DisplayOptions = {
  token?: string;
  body?: unknown;
  signal?: AbortSignal;
  historyAfter?: number;
};

async function fetchDisplay(method: Method, options: DisplayOptions, etag?: string) {
  const headers = new Headers();
  if (etag) headers.set("If-None-Match", etag);
  if (options.token) headers.set("Authorization", "Bearer " + options.token);
  if (options.body !== undefined) headers.set("Content-Type", "application/json");
  let response: Response;
  try {
    const path = options.historyAfter === undefined ? "/api/display" : "/api/display?historyAfter=" + options.historyAfter;
    response = await fetch(path, {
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
      etag = undefined;
    }
    if (!controller.signal.aborted) timer = window.setTimeout(() => void read(), interval);
  }

  void read();
  return () => {
    controller.abort();
    window.clearTimeout(timer);
  };
}

// Live display updates stay independent of catch-up. Paging only runs when
// revisions were missed, for example while the display tab was asleep.
export function observeViewerDisplay(token: string, onUpdate: (state: DisplayUpdate) => void,
  onError: (error: unknown) => boolean) {
  const controller = new AbortController();
  const roomKey = crypto.subtle.digest("SHA-256", new TextEncoder().encode(token)).then(digest =>
    Array.from(new Uint8Array(digest), byte => byte.toString(16).padStart(2, "0")).join(""));
  let cursor: number | undefined;
  let pending: DisplayUpdate | undefined;
  let syncing = false;
  let retry: number | undefined;
  let connected = false;
  let finishRead: ReturnType<typeof beginRoomHistoryRead> | undefined = beginRoomHistoryRead();

  function releaseRead() {
    finishRead?.();
    finishRead = undefined;
  }

  async function sync() {
    if (!pending || syncing || !connected || controller.signal.aborted) return;
    syncing = true;
    finishRead ??= beginRoomHistoryRead();
    try {
      const room = await roomKey;
      cursor ??= await readRoomCursor(room);
      while (pending && !controller.signal.aborted) {
        const state: DisplayUpdate = pending;
        // Save the currently visible question even when older entries need
        // network recovery.
        if (state.snapshot) await saveDisplayHistory(state.snapshot, state.revision);
        if (state.revision > cursor + 1) {
          const page: { items: { revision: number; snapshot: DisplaySnapshot }[]; hasMore: boolean } =
            await requestDisplay("GET", { token, signal: controller.signal, historyAfter: cursor });
          for (const item of page.items) {
            if (item.revision <= cursor) throw new Error("历史记录页序异常。");
            await saveDisplayHistory(item.snapshot, item.revision);
            cursor = item.revision;
          }
          if (page.hasMore) {
            if (!page.items.length) throw new Error("历史记录页为空。");
            await writeRoomCursor(room, cursor);
            continue;
          }
        }
        cursor = Math.max(state.revision, cursor);
        await writeRoomCursor(room, cursor);
        if (state === pending) pending = undefined;
      }
    } catch {
      if (connected && !controller.signal.aborted) {
        reportRoomHistoryRetry();
        retry = window.setTimeout(() => void sync(), 4_000);
      }
    } finally {
      syncing = false;
      if (!pending || !connected || controller.signal.aborted) releaseRead();
    }
  }

  const stop = observeDisplay(token, state => {
    connected = true;
    onUpdate(state);
    if (!syncing && !pending && cursor !== undefined && cursor >= state.revision) {
      releaseRead();
      return;
    }
    pending = state;
    window.clearTimeout(retry);
    void sync();
  }, error => {
    connected = false;
    releaseRead();
    return onError(error);
  });
  return () => {
    stop();
    controller.abort();
    window.clearTimeout(retry);
    releaseRead();
  };
}
