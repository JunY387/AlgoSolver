"use client";

import { useEffect, useRef, useState, type FormEvent } from "react";
import { ArrowLeft, ArrowRight, BookUser, FileText, FolderOpen, LockKeyhole, PencilLine, ShieldCheck, Smartphone, X } from "lucide-react";
import Editor from "./editor";
import { deriveKeys, emptyContents, inspectVault, remove, save, unlock, validate,
  type Contents, type Metadata, type Vault } from "./vault";
import s from "./background.module.css";

type Props = {
  current: Vault | null;
  showCapture?: boolean;
  onChange: (vault: Vault | null) => void;
  onCancel: () => void;
};

export default function BackgroundDialog({ current, showCapture, onChange, onCancel }: Props) {
  const dialog = useRef<HTMLDialogElement>(null);
  const [mode, setMode] = useState<"entry" | "edit" | "create" | "delete">(current ? "edit" : "entry");
  const [meta, setMeta] = useState<Metadata>();
  const [vault, setVault] = useState(current);
  const [draft, setDraft] = useState<Contents>(() => current?.data ?? emptyContents());
  const [error, setError] = useState("");
  const [working, setWorking] = useState("");
  const [dirty, setDirty] = useState(false);
  const [retry, setRetry] = useState(0);
  const editing = mode === "edit";
  const busy = !!working;
  const existing = mode === "entry" && meta?.exists;
  const local = typeof window !== "undefined" && ["127.0.0.1", "localhost"].includes(window.location.hostname);

  useEffect(() => {
    const node = dialog.current!;
    node.showModal();
    return () => node.close();
  }, []);

  useEffect(() => {
    if (current) return;
    let cancelled = false;
    inspectVault().then(value => {
      if (!cancelled) setMeta(value);
    }, reason => {
      if (!cancelled) setError(reason instanceof Error ? reason.message : "暂时无法读取背景库。");
    });
    return () => { cancelled = true; };
  }, [current, retry]);

  function exit() {
    if (busy) return;
    if (dirty && !window.confirm("放弃尚未保存的修改？")) return;
    onCancel();
  }

  async function run(label: string, task: () => Promise<void>) {
    if (busy) return;
    setWorking(label);
    setError("");
    try {
      await task();
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : "操作失败，请重试。");
    } finally {
      setWorking("");
    }
  }

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = event.currentTarget;
    const fields = new FormData(form);
    const password = String(fields.get("password") ?? "");
    if (mode === "entry" && meta) {
      if (!meta.exists) {
        setMode("edit");
        return;
      }
      const edit = (event.nativeEvent as SubmitEvent).submitter?.getAttribute("value") === "edit";
      void run("正在解锁", async () => {
        const result = await unlock(password, meta.salt);
        if (!edit) return onChange(result);
        setVault(result);
        setDraft(result.data);
        setMode("edit");
      });
    } else if (mode === "create") {
      void run("正在加密保存", async () => {
        if (password !== fields.get("repeat")) throw new Error("两次输入的密码不一致。");
        const setup = String(fields.get("setup") ?? "").trim();
        if (meta?.setupRequired && !/^[!-~]{32,256}$/.test(setup)) throw new Error("请输入部署时设置的初始化密钥。");
        const keys = await deriveKeys(password);
        onChange(await save(draft, keys, 0, setup));
      });
    } else if (mode === "delete" && vault) {
      void run("正在删除", async () => {
        const verified = await deriveKeys(password, vault.keys.salt);
        if (verified.proof !== vault.keys.proof) throw new Error("密码不正确，背景库仍然保留。");
        await remove(vault);
        onChange(null);
      });
    }
  }

  function commit() {
    void run("正在保存", async () => {
      validate(draft);
      if (!vault) return setMode("create");
      onChange(dirty ? await save(draft, vault.keys, vault.revision) : vault);
    });
  }

  const disabled = !meta || (!meta.exists && !meta.setupEnabled);
  return (
    <dialog className={s.dialog} ref={dialog} data-editor={editing} aria-labelledby="background-title"
      onCancel={e => { e.preventDefault(); exit(); }}>
      {editing ? (
        <>
          <header className={s.header}>
            <span className={s.badge}><BookUser size={23} /></span>
            <div>
              <h2 id="background-title">编辑背景库</h2>
              <p>{local ? "本机背景库 · 保存后在本次练习中启用" : "云端背景库 · 可导出加密备份，在 Windows 本机生成回答"}</p>
            </div>
            <button className={s.icon} type="button" disabled={busy} aria-label="关闭编辑器" onClick={exit}><X size={20} /></button>
          </header>
          <Editor data={draft} vault={vault} busy={busy} run={run} onDelete={() => { setError(""); setMode("delete"); }}
            update={data => { setDraft(data); setDirty(true); setError(""); }} />
          {error && <p className={s.error} role="alert">{error}</p>}
          <footer className={s.footer}>
            <small><ShieldCheck size={16} />{working || "在浏览器加密后保存"}</small>
            <button type="button" disabled={busy} onClick={exit}>{current ? "取消" : "跳过，直接使用"}</button>
            <button type="button" className={s.primary} disabled={busy} onClick={commit}>
              {vault && !dirty ? "使用这份背景" : "保存并使用"}<ArrowRight size={16} />
            </button>
          </footer>
        </>
      ) : (
        <form className={s.gate} key={mode} onSubmit={submit}>
          {mode !== "entry" && <button className={s.back} type="button" disabled={busy}
            onClick={() => { setError(""); setMode("edit"); }}><ArrowLeft size={16} />返回编辑</button>}
          {mode === "entry" ? (
            <>
              <div className={s.art} aria-hidden="true">
                <span><FileText size={34} /></span><span><FolderOpen size={38} /></span><i><LockKeyhole size={16} /></i>
              </div>
              <h2 id="background-title">个人背景库</h2>
              {existing ? <>
                <p>解锁后，Relay 会根据你保存的简历和项目经历生成参考回答。</p>
                <label>背景库密码
                  <input type="password" name="password" autoComplete="current-password" required maxLength={256}
                    placeholder="输入独立密码" disabled={busy} />
                </label>
              </> : <>
                <p>添加简历、项目和个人经历，让模拟面试的参考回答更贴合你的背景。</p>
                {meta && !meta.exists && !meta.setupEnabled && <p role="status" className={s.error}>
                  云端背景库还未开放。请由部署者设置初始化密钥后再创建。
                </p>}
              </>}
              {error && <p className={s.error} role="alert">{error}</p>}
              {!meta && error ? <button type="button" onClick={() => { setError(""); setRetry(r => r + 1); }}>重新连接</button>
                : <div className={s.entries}>
                  {existing && <button type="submit" className={s.primary} disabled={busy} value="use">
                    {working || "解锁并使用"}<ArrowRight size={17} />
                  </button>}
                  <button type="submit" value="edit" className={existing ? undefined : s.primary}
                    disabled={disabled || busy}><PencilLine size={16} />编辑背景库</button>
                </div>}
              <button type="button" className={s.skip} disabled={busy} onClick={onCancel}>跳过，直接使用</button>
              <small><ShieldCheck size={15} />{existing ? "跳过后，本次练习不会读取背景资料。" : "独立密码保护，跳过也能练习。"}</small>
              {showCapture && <a className={s.capture} href="/relay/capture">
                <Smartphone size={16} />用这台设备作为收录端<ArrowRight size={15} />
              </a>}
            </>
          ) : mode === "create" ? (
            <>
              <h2 id="background-title">设置独立密码</h2>
              <p>下次用这个密码解锁资料。请妥善保管，忘记后无法恢复。</p>
              <label>背景库密码<input type="password" name="password" autoComplete="new-password"
                placeholder="至少 12 个字符" minLength={12} maxLength={256} required disabled={busy} /></label>
              <label>确认密码<input type="password" name="repeat" autoComplete="new-password"
                placeholder="再次输入密码" required maxLength={256} disabled={busy} /></label>
              {meta?.setupRequired && <label>首次创建密钥<input type="password" name="setup" autoComplete="off"
                placeholder="部署者设置的 RELAY_VAULT_SETUP" required maxLength={256} disabled={busy} /></label>}
              {error && <p className={s.error} role="alert">{error}</p>}
              <button type="submit" className={s.primary} disabled={busy}><LockKeyhole size={16} />{working || "加密保存并使用"}</button>
            </>
          ) : (
            <>
              <h2 id="background-title">删除背景库？</h2>
              <p>删除此处保存的简历原件、项目和全部文字。已导出的备份不受影响。</p>
              <label>输入独立密码确认删除<input type="password" name="password" autoComplete="current-password" required disabled={busy} /></label>
              {error && <p className={s.error} role="alert">{error}</p>}
              <button className={s.danger} type="submit" disabled={busy}>{working || "确认删除背景库"}</button>
            </>
          )}
        </form>
      )}
    </dialog>
  );
}
