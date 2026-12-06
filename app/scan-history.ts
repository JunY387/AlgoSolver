"use client";

import { useEffect, useSyncExternalStore } from "react";
import type { Answer, ScanEntry } from "./scan-session";
import type { DisplaySnapshot } from "./display-snapshot";
import type { SessionPdfProblem } from "./session-pdf";

export type HistoryRecord = SessionPdfProblem & {
  id: string;
  savedAt: number;
  phase: ScanEntry["phase"];
  statementPhoto?: string;
};

type Stored = HistoryRecord & { version: number; fromScanner: boolean };
type HistoryState = { records: HistoryRecord[]; loading: boolean; error: string };
const initial: HistoryState = { records: [], loading: true, error: "" };
let state = initial;
const entries = new Map<string, Stored>();
const listeners = new Set<() => void>();
const storeName = "questions";
let loading: Promise<void> | undefined;
let db: IDBDatabase | undefined;
let channel: BroadcastChannel | undefined;
let initialized = false;
let pendingRoomReads = 0;
let diskError = "";
let roomError = "";

function publish(recordsChanged = false) {
  state = { loading: !initialized || pendingRoomReads > 0, error: roomError || diskError,
    records: recordsChanged ? Array.from(entries.values()).sort((a, b) => b.savedAt - a.savedAt || a.id.localeCompare(b.id)) : state.records };
  for (const listener of listeners) listener();
}

function shouldReplace(old: Stored | undefined, record: Stored) {
  if (!old || record.version !== old.version) return !old || record.version > old.version;
  if (old.fromScanner !== record.fromScanner) return record.fromScanner;
  // A newly paired screen may receive the original photo just after it
  // received the identical transcription without images.
  return !old.statementPhoto && !!record.statementPhoto;
}

function accept(record: Stored) {
  const old = entries.get(record.id);
  if (!shouldReplace(old, record)) return;
  entries.set(record.id, old ? { ...record, savedAt: old.savedAt, statementPhoto: record.statementPhoto ?? old.statementPhoto } : record);
  publish(true);
}

function markTemporary() {
  diskError = "浏览器暂时无法保存历史记录，请在离开前下载 PDF。";
  publish();
}

function requestValue<T>(request: IDBRequest<T>): Promise<T> {
  return new Promise((resolve, reject) => {
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error);
  });
}

async function save(record: Stored) {
  if (!shouldReplace(entries.get(record.id), record)) return;
  if (!db) { accept(record); return; }
  try {
    // Read and replace in the same transaction. A lagging paired tab must
    // never overwrite the scanner's newer transcription or complete answer.
    const tx = db.transaction(storeName, "readwrite");
    const objectStore = tx.objectStore(storeName);
    let changed = false;
    let latest = record;
    const previous = objectStore.get(record.id) as IDBRequest<Stored | undefined>;
    previous.onsuccess = () => {
      if (shouldReplace(previous.result, record)) {
        // Keep the original capture time and image when a later frame adds an answer.
        if (previous.result) latest = { ...record, savedAt: previous.result.savedAt,
          statementPhoto: record.statementPhoto ?? previous.result.statementPhoto };
        objectStore.put(latest);
        changed = true;
      } else if (previous.result) latest = previous.result;
    };
    await new Promise<void>((resolve, reject) => {
      tx.oncomplete = () => resolve();
      tx.onabort = tx.onerror = () => reject(tx.error);
    });
    accept(latest);
    if (changed) channel?.postMessage(record.id);
  } catch {
    accept(record);
    markTemporary();
  }
}

function fromAnswer(answer: Answer, id: string, savedAt: number, statementPhoto?: string): HistoryRecord {
  return { id, savedAt, phase: answer.status === "solved" ? "solved" : "failed", number: "", title: answer.title, kind: answer.kind ?? "algorithm",
    statement: answer.statement, statementPhoto, summary: answer.summary, approach: answer.approach,
    complexity: answer.complexity, code: answer.code, options: answer.options, selectedOptions: answer.selectedOptions,
    editor: answer.editor };
}

function observeOtherTabs(database: IDBDatabase) {
  if (typeof BroadcastChannel === "undefined") return;
  try {
    channel = new BroadcastChannel("algorithm-camera-history-changes");
    channel.onmessage = async ({ data }) => {
      if (typeof data !== "string") return;
      try {
        const record: Stored | undefined = await requestValue(database.transaction(storeName).objectStore(storeName).get(data));
        if (record) accept(record);
      } catch { markTemporary(); }
    };
  } catch { /* Cross-tab updates are optional when broadcast is unavailable. */ }
}

async function initialize() {
  try {
    const open = indexedDB.open("algorithm-camera-scan-history", 1);
    open.onupgradeneeded = () => {
      open.result.createObjectStore(storeName, { keyPath: "id" });
      open.result.createObjectStore("room-cursors");
    };
    db = await requestValue(open);
    observeOtherTabs(db);
    const all: Stored[] = await requestValue(db.transaction(storeName).objectStore(storeName).getAll());
    for (const record of all) if (shouldReplace(entries.get(record.id), record)) entries.set(record.id, record);
  } catch { markTemporary(); }

  initialized = true;
  publish(true);
}

function ready() {
  return loading ??= initialize();
}

function subscribe(listener: () => void) {
  listeners.add(listener);
  return () => { listeners.delete(listener); };
}

export function useScanHistory(): HistoryState {
  useEffect(() => { void ready(); }, []);
  return useSyncExternalStore(subscribe, () => state, () => initial);
}

export function beginRoomHistoryRead() {
  pendingRoomReads++;
  publish();
  return () => {
    pendingRoomReads--;
    roomError = "";
    publish();
  };
}

export function reportRoomHistoryRetry() {
  if (roomError) return;
  roomError = "正在重试同步配对期间的历史记录。";
  publish();
}

export async function readRoomCursor(room: string): Promise<number> {
  await ready();
  try {
    if (db) return (await requestValue(db.transaction("room-cursors").objectStore("room-cursors").get(room))) ?? 0;
  } catch { markTemporary(); }
  return 0;
}

export async function writeRoomCursor(room: string, revision: number) {
  if (!db || diskError) return;
  try {
    await requestValue(db.transaction("room-cursors", "readwrite").objectStore("room-cursors").put(revision, room));
  } catch { markTemporary(); }
}

export function historyFromEntry(entry: ScanEntry): HistoryRecord {
  const answer = entry.answer;
  return { id: entry.historyId, savedAt: entry.savedAt, phase: entry.phase, number: entry.problem.number,
    title: entry.problem.title, kind: entry.problem.kind, statement: entry.statementTranscript || entry.problem.statement,
    statementPhoto: entry.statementPhoto, code: answer?.code ?? "", summary: answer?.summary ?? entry.problem.summary,
    approach: answer?.approach ?? "", complexity: answer?.complexity ?? "", editor: answer?.editor,
    options: answer?.options ?? entry.problem.options, selectedOptions: answer?.selectedOptions ?? [] };
}

export async function saveScanHistory(record: HistoryRecord, version: number, fromScanner = true) {
  await ready();
  await save({ ...record, version, fromScanner });
}

export function savePhotoHistory(answer: Answer, id: string = crypto.randomUUID(), statementPhoto?: string, version = 1) {
  return saveScanHistory(fromAnswer(answer, id, Date.now(), statementPhoto), version);
}

export async function saveDisplayHistory(snapshot: DisplaySnapshot, revision: number) {
  if (!snapshot.historyId || (!snapshot.title && !snapshot.statement && !snapshot.code)) return;
  const { title, kind, phase, statement, statementPhoto, options, selectedOptions, code, summary, approach, complexity, editor } = snapshot;
  await saveScanHistory({ id: snapshot.historyId, savedAt: snapshot.savedAt ?? Date.now(), phase, number: snapshot.number ?? "",
    title, kind, statement, statementPhoto, options, selectedOptions, code, summary, approach, complexity, editor },
    snapshot.historyVersion ?? revision, false);
}
