import { z } from "zod";

const api = "/api/relay-background";
const utf8 = new TextEncoder();
const format = "relay-background-v1";
export const profileLimit = 160 * 1024;
export const fileLimit = 5 * 1024 * 1024;
export const projectLimit = 20;
const salt = z.string().regex(/^[0-9a-f]{32}$/);
const revision = z.number().int().positive().safe();
const metadata = z.discriminatedUnion("exists", [
  z.object({ exists: z.literal(true), salt, revision, setupRequired: z.literal(false) }),
  z.object({ exists: z.literal(false), setupRequired: z.boolean(), setupEnabled: z.boolean() }),
]);
const envelope = z.object({
  salt, revision, iv: z.string().regex(/^[0-9a-f]{24}$/),
  ciphertext: z.string().min(24).max(10 * 1024 * 1024),
});
const project = z.object({ name: z.string(), url: z.string(), description: z.string() }).strict();
const profile = z.object({
  resume: z.string(), education: z.string(), experience: z.string(),
  projects: z.array(project).max(projectLimit), stories: z.string(), notes: z.string(),
}).strict();
const contents = z.object({
  profile,
  attachment: z.object({
    name: z.string().max(255).regex(/^[^/\\\x00-\x1F]+\.(pdf|docx|md|txt)$/i),
    base64: z.string().max(Math.ceil(fileLimit / 3) * 4),
  }).strict().nullable(),
}).strict();

export type Metadata = z.infer<typeof metadata>;
export type Background = z.infer<typeof profile>;
export type Contents = z.infer<typeof contents>;
export type Keys = { salt: string; key: CryptoKey; proof: string };
export type Vault = { keys: Keys; revision: number; data: Contents };
export function emptyContents(): Contents {
  return { profile: { resume: "", education: "", experience: "", projects: [], stories: "", notes: "" }, attachment: null };
}

export function profileSize(data: Background) {
  return utf8.encode(JSON.stringify(data)).byteLength;
}

export function validate(data: Contents) {
  if (!contents.safeParse(data).success) throw new Error("背景库格式无效，请检查附件名称和项目数量。");
  const p = data.profile;
  if (profileSize(p) > profileLimit) throw new Error("资料文字超过 160 KB，请精简简历、项目或补充信息。");
  if (![p.resume, p.education, p.experience, p.stories, p.notes].some(v => v.trim()) && !p.projects.length) {
    throw new Error("请先添加简历、项目或其他背景资料。");
  }
  for (const [index, item] of p.projects.entries()) {
    if (!item.name.trim() && !item.description.trim() && !item.url.trim()) {
      throw new Error("请填写或移除第 " + (index + 1) + " 个空项目。");
    }
    if (item.url) {
      try {
        const url = new URL(item.url);
        if (!["http:", "https:"].includes(url.protocol) || url.username || url.password) throw new Error();
      } catch {
        throw new Error("第 " + (index + 1) + " 个项目需要有效的 http 或 https 链接，请勿包含账号或密码。");
      }
    }
  }
}

export function encode(bytes: Uint8Array) {
  const chunks = [];
  for (let i = 0; i < bytes.length; i += 24576) {
    chunks.push(String.fromCharCode(...bytes.subarray(i, i + 24576)));
  }
  return btoa(chunks.join(""));
}

function decode(text: string) {
  const raw = atob(text);
  const bytes = new Uint8Array(raw.length);
  for (let i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
  return bytes;
}

function hex(bytes: Uint8Array) {
  return Array.from(bytes, x => x.toString(16).padStart(2, "0")).join("");
}
function unhex(text: string) {
  return new Uint8Array(text.match(/../g)!.map(x => parseInt(x, 16)));
}

export async function deriveKeys(password: string, saltHex?: string): Promise<Keys> {
  if (!globalThis.crypto?.subtle) throw new Error("请使用 HTTPS 或本机地址打开 Relay。");
  if (!saltHex && (password.trim().length < 12 || password.length > 256)) {
    throw new Error("请设置 12 至 256 位独立密码，建议使用一段不易猜到的长短语。");
  }
  const seed = saltHex ? unhex(salt.parse(saltHex)) : crypto.getRandomValues(new Uint8Array(16));
  const input = await crypto.subtle.importKey("raw", utf8.encode(password), "PBKDF2", false, ["deriveBits"]);
  const master = await crypto.subtle.deriveBits(
    { name: "PBKDF2", hash: "SHA-256", iterations: 600_000, salt: seed }, input, 256);
  // D1 authenticates the bearer proof. It never receives the independent encryption key.
  const root = await crypto.subtle.importKey("raw", master, "HKDF", false, ["deriveKey", "deriveBits"]);
  new Uint8Array(master).fill(0);
  const params = (purpose: string) => ({
    name: "HKDF", hash: "SHA-256", salt: seed, info: utf8.encode(format + "/" + purpose),
  });
  const key = await crypto.subtle.deriveKey(params("encryption"), root,
    { name: "AES-GCM", length: 256 }, false, ["encrypt", "decrypt"]);
  const proof = hex(new Uint8Array(await crypto.subtle.deriveBits(params("auth"), root, 256)));
  return { salt: hex(seed), key, proof };
}

export async function seal(data: Contents, keys: Keys) {
  validate(data);
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const bytes = utf8.encode(JSON.stringify(data));
  try {
    const ciphertext = await crypto.subtle.encrypt(
      { name: "AES-GCM", iv, additionalData: utf8.encode(format) }, keys.key, bytes);
    return { salt: keys.salt, iv: hex(iv), ciphertext: encode(new Uint8Array(ciphertext)) };
  } finally {
    bytes.fill(0);
  }
}

export async function openEnvelope(input: unknown, keys: Keys): Promise<Vault> {
  const box = envelope.parse(input);
  if (box.salt !== keys.salt) throw new Error("背景库已更换，请重新解锁。");
  let bytes: ArrayBuffer;
  try {
    bytes = await crypto.subtle.decrypt({ name: "AES-GCM", iv: unhex(box.iv), additionalData: utf8.encode(format) },
      keys.key, decode(box.ciphertext));
  } catch {
    throw new Error("密码不正确或加密资料已损坏。");
  }
  try {
    const data = contents.parse(JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes)));
    validate(data);
    if (data.attachment && atob(data.attachment.base64).length > fileLimit) throw new Error();
    return { keys, revision: box.revision, data };
  } catch {
    throw new Error("无法读取这份背景库的内容，请检查备份版本。");
  } finally {
    new Uint8Array(bytes).fill(0);
  }
}

async function request(method: string, proof?: string, data?: object, setup?: string) {
  const headers = new Headers();
  if (proof) headers.set("Authorization", "Bearer " + proof);
  if (setup) headers.set("X-Relay-Setup", setup);
  if (data) headers.set("Content-Type", "application/json");
  let response: Response;
  let result;
  try {
    response = await fetch(api, {
      method, headers, body: data ? JSON.stringify(data) : undefined,
      cache: "no-store", redirect: "error", signal: AbortSignal.timeout(30_000),
    });
    result = await response.json();
  } catch {
    throw new Error("无法连接背景库。请检查网络，或跳过后直接使用 Relay。");
  }
  if (!response.ok) {
    if (response.status === 401) throw new Error("背景库密码不正确，请重试。");
    if (response.status === 409) throw new Error("其他窗口已更新背景库。请重新解锁后再编辑，避免覆盖新内容。");
    const problem = z.object({ error: z.string() }).safeParse(result);
    throw new Error(problem.success ? problem.data.error : "背景库暂时不可用，请稍后再试。");
  }
  return result as unknown;
}

export async function inspectVault() {
  return metadata.parse(await request("GET"));
}

export async function unlock(password: string, saltHex: string) {
  const keys = await deriveKeys(password, saltHex);
  return openEnvelope(await request("POST", keys.proof), keys);
}

export async function save(data: Contents, keys: Keys, current: number, setup?: string): Promise<Vault> {
  const encrypted = await seal(data, keys);
  const reply = await request("PUT", keys.proof, { ...encrypted, revision: current }, setup);
  return { keys, data, revision: z.object({ revision }).parse(reply).revision };
}

export async function remove(vault: Vault) {
  z.object({ ok: z.literal(true) }).parse(await request("DELETE", vault.keys.proof, { revision: vault.revision }));
}

function download(name: string, data: BlobPart) {
  const url = URL.createObjectURL(new Blob([data], { type: "application/octet-stream" }));
  const link = document.createElement("a");
  link.href = url;
  link.download = name;
  link.click();
  window.setTimeout(() => URL.revokeObjectURL(url), 30_000);
}
export function downloadOriginal(file: NonNullable<Contents["attachment"]>) {
  download(file.name, decode(file.base64));
}

export async function exportBackup(vault: Vault) {
  const packet = { format, revision: vault.revision, ...await seal(vault.data, vault.keys) };
  download("Relay-background.json", JSON.stringify(packet));
}

export async function importBackup(file: File, password: string) {
  if (file.size > 11 * 1024 * 1024) throw new Error("备份过大，请选择 Relay 导出的加密 JSON 文件。");
  let packet;
  try {
    packet = envelope.extend({ format: z.literal(format) }).parse(JSON.parse(await file.text()));
  } catch {
    throw new Error("请使用 Relay 导出的背景库加密备份。");
  }
  return (await openEnvelope(packet, await deriveKeys(password, packet.salt))).data;
}
