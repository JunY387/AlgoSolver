import { useState, type ChangeEvent } from "react";
import {
  Archive, BookOpen, BriefcaseBusiness, Download, FileText, FolderGit2, GraduationCap,
  MessageSquareText, Plus, Trash2, Upload,
} from "lucide-react";
import { importDocument } from "./import-document";
import { downloadOriginal, encode, exportBackup, importBackup, profileLimit, profileSize, projectLimit,
  type Background, type Contents, type Vault } from "./vault";
import s from "./background.module.css";

type Props = {
  data: Contents;
  vault: Vault | null;
  busy: boolean;
  run: (label: string, task: () => Promise<void>) => Promise<void>;
  update: (data: Contents) => void;
  onDelete: () => void;
};

const pages = [
  ["resume", "个人简历", FileText],
  ["work", "教育与工作", BriefcaseBusiness],
  ["projects", "项目经历", FolderGit2],
  ["stories", "个人故事", MessageSquareText],
  ["notes", "补充资料", BookOpen],
  ["manage", "备份与管理", Archive],
] as const;

function githubSlug(link: string) {
  const match = /^https:\/\/github\.com\/([\w-]+)\/([\w.-]+)\/?$/i.exec(link.trim());
  if (!match) return null;
  const repo = match[2].replace(/\.git$/i, "");
  return /^[.]+$/.test(repo) || !repo ? null : match[1] + "/" + repo;
}

async function publicReadme(slug: string) {
  // Only the public owner/repo goes to GitHub, never a token or profile text.
  const response = await fetch("https://api.github.com/repos/" + slug + "/readme", {
    headers: { Accept: "application/vnd.github.raw+json" }, credentials: "omit",
    referrerPolicy: "no-referrer", redirect: "error", signal: AbortSignal.timeout(12000),
  }).catch(() => null);
  if (!response?.ok || !response.body) throw new Error("无法读取公开 README，请检查地址或直接填写项目说明。");
  const reader = response.body.pipeThrough(new TextDecoderStream()).getReader();
  let text = "";
  while (text.length <= 8000) {
    const { value, done } = await reader.read();
    if (done) break;
    text += value;
  }
  await reader.cancel();
  if (!text.trim()) throw new Error("README 为空，请直接填写项目说明。");
  return text.slice(0, 8000).trim();
}

function takeFile(event: ChangeEvent<HTMLInputElement>) {
  const file = event.target.files?.[0];
  event.target.value = "";
  return file;
}

export default function Editor({ data, vault, busy, run, update, onDelete }: Props) {
  const [page, setPage] = useState<typeof pages[number][0]>("resume");
  const [backup, setBackup] = useState<File>();
  const [backupPassword, setBackupPassword] = useState("");
  const { profile: p, attachment } = data;
  const bytes = profileSize(p);
  const set = (values: Partial<Background>) => update({ ...data, profile: { ...p, ...values } });
  const project = (index: number, patch: Partial<Background["projects"][number]>) =>
    set({ projects: p.projects.map((v, i) => i === index ? { ...v, ...patch } : v) });

  function upload(event: ChangeEvent<HTMLInputElement>) {
    const file = takeFile(event);
    if (!file || ((attachment || p.resume.trim()) && !window.confirm("用这份文件替换原简历和已编辑的简历正文？"))) return;
    void run("正在提取简历", async () => {
      const resume = await importDocument(file);
      update({ profile: { ...p, resume }, attachment: {
        name: file.name, base64: encode(new Uint8Array(await file.arrayBuffer())),
      } });
    });
  }

  return (
    <div className={s.editor}>
      <nav aria-label="背景库分类">
        {pages.map(([id, title, Icon]) => (
          <button key={id} type="button" disabled={busy} aria-pressed={page === id} onClick={() => setPage(id)}>
            <Icon size={17} />{title}
          </button>
        ))}
        <span data-over={bytes > profileLimit}>文字 {(bytes / 1024).toFixed(1)} / 160 KB</span>
      </nav>
      <fieldset key={page} className={s.fields} disabled={busy}>
        {page === "resume" && <>
          <h3>个人简历</h3>
          <p>导入文件后可修改提取的文字。回答时只使用正文，原件另外加密保存。</p>
          <label className={s.drop}>
            <Upload size={22} />
            <strong>{attachment ? "替换简历文件" : "选择简历文件"}</strong>
            <span>PDF、DOCX、TXT 或 Markdown · 最多 5 MB</span>
            <input type="file" accept=".pdf,.docx,.txt,.md" aria-label="选择简历文件" onChange={upload} />
          </label>
          {attachment && <div className={s.file}>
            <span>{attachment.name}</span>
            <button type="button" aria-label="下载简历原件" title="下载简历原件" onClick={() => downloadOriginal(attachment)}>
              <Download size={16} />
            </button>
            <button type="button" aria-label="移除原件并保留正文" title="移除原件并保留正文"
              onClick={() => update({ ...data, attachment: null })}><Trash2 size={16} /></button>
          </div>}
          <label>简历正文
            <textarea rows={8} value={p.resume} placeholder="也可以直接粘贴简历。建议删去住址、电话等与面试无关的信息。"
              onChange={e => set({ resume: e.target.value })} />
          </label>
        </>}
        {page === "work" && <>
          <h3>教育与工作</h3>
          <p>补充简历里没有展开的课程、实习和工作成果。</p>
          <label><span><GraduationCap size={17} />教育背景</span>
            <textarea rows={5} value={p.education} placeholder="学校、专业、相关课程或研究方向" onChange={e => set({ education: e.target.value })} />
          </label>
          <label>工作经历
            <textarea rows={6} value={p.experience} placeholder="公司、岗位、负责的功能和可核实的成果" onChange={e => set({ experience: e.target.value })} />
          </label>
        </>}
        {page === "projects" && <>
          <h3>项目经历</h3>
          <p>填写项目链接和你的实际贡献。公开 GitHub 仓库可手动读取 README，其他链接仅作记录。</p>
          {p.projects.map((item, i) => {
            const slug = githubSlug(item.url);
            return <section className={s.project} key={i}>
              <div className={s.file}>
                <strong>项目 {i + 1}</strong>
                <button type="button" aria-label={"移除项目 " + (i + 1)} onClick={() => set({ projects: p.projects.filter((_, j) => i !== j) })}>
                  <Trash2 size={16} />移除
                </button>
              </div>
              <label>项目名称<input value={item.name} placeholder="项目名称或仓库名" onChange={e => project(i, { name: e.target.value })} /></label>
              <label>项目链接<input type="url" value={item.url} placeholder="https://github.com/..." onChange={e => project(i, { url: e.target.value.trim() })} /></label>
              {slug && <div className={s.fetch}>
                <button type="button" onClick={() => void run("正在读取项目说明", async () => {
                  const readme = await publicReadme(slug);
                  project(i, { description: (item.description + "\n\nREADME\n" + readme).trim() });
                })}>从 GitHub 读取 README</button>
                <small>将向 GitHub 请求此仓库的前 8,000 字符。保存前请核对内容。</small>
              </div>}
              <label>项目说明与个人贡献
                <textarea rows={5} value={item.description} placeholder="要解决的问题、技术选型、你做了哪些工作、结果如何"
                  onChange={e => project(i, { description: e.target.value })} />
              </label>
            </section>;
          })}
          <button type="button" className={s.add} disabled={p.projects.length >= projectLimit}
            onClick={() => set({ projects: [...p.projects, { name: "", url: "", description: "" }] })}>
            <Plus size={17} />添加项目{p.projects.length >= projectLimit && "（已达上限）"}
          </button>
        </>}
        {page === "stories" && <>
          <h3>个人故事</h3>
          <p>为团队分歧、失败复盘、领导力等行为面试题准备真实例子。</p>
          <label>经历与收获
            <textarea rows={13} value={p.stories} placeholder="按情境、任务、行动、结果整理。多个故事之间可以空一行。"
              onChange={e => set({ stories: e.target.value })} />
          </label>
        </>}
        {page === "notes" && <>
          <h3>补充资料</h3>
          <p>记录希望 Relay 提前了解的内容，例如目标岗位、职位描述和相关技术背景。</p>
          <label>其他背景信息
            <textarea rows={13} value={p.notes} placeholder="添加有助于理解你经历的事实和细节，不要填写密钥或账号密码。"
              onChange={e => set({ notes: e.target.value })} />
          </label>
        </>}
        {page === "manage" && <>
          <h3>备份与管理</h3>
          <p>本机与云端分别保存资料。用加密备份迁移，或在另一台展示电脑上恢复。</p>
          {vault && <button type="button" onClick={() => void run("正在导出", () => exportBackup(vault))}>
            <Download size={16} />导出已保存的加密备份
          </button>}
          <label>导入备份<input type="file" accept=".json" onChange={e => setBackup(takeFile(e))} /></label>
          {backup && <>
            <label>备份密码<input type="password" autoComplete="off" value={backupPassword} onChange={e => setBackupPassword(e.target.value)} /></label>
            <button type="button" disabled={!backupPassword} onClick={() => void run("正在解密备份", async () => {
              const restored = await importBackup(backup, backupPassword);
              if (!window.confirm("用备份替换当前编辑内容？保存后才会更新背景库。")) return;
              update(restored);
              setBackup(undefined);
              setBackupPassword("");
              setPage("resume");
            })}>解密并载入编辑器</button>
          </>}
          {vault && <button className={s.remove} type="button" onClick={onDelete}><Trash2 size={16} />删除背景库</button>}
        </>}
      </fieldset>
    </div>
  );
}
