# Relay 个人背景库

在展示电脑打开 [Relay](http://127.0.0.1:5173/relay) 或 [灵敏度测试](http://127.0.0.1:5173/relay/test)。入口弹窗有两种选择。

- 选「跳过，直接使用」可以开始普通练习。此时只检查背景库是否存在，不读取简历与项目正文。
- 选「编辑背景库」，导入简历或粘贴文字，按需填写教育、工作、项目、个人故事与补充信息。首次保存时设置至少 12 个字符的独立密码。下次打开可直接解锁使用，也可输入密码后编辑。

启用背景库后，点「试答自我介绍」可使用内置问题测试效果，无需打开麦克风。收音和外放测试时，本机程序会按问题挑选相关段落给 Qwen。普通技术题仍可匹配题库。模型可能误解资料，请核对姓名、事实、数字和个人贡献。

## 内容和访问范围

- 可保留一份简历原件，支持 PDF、DOCX、TXT 和 Markdown，最多 5 MiB。PDF 最多 40 页，扫描件请先做文字识别。导入的正文上限为 96 KiB。修改正文不会改写原件。
- 全部文字和链接合计最多 160 KiB，项目最多 20 个。一般链接仅作为记录。对公开的 GitHub 仓库，可手动点「从 GitHub 读取 README」，浏览器会向 GitHub 请求这份公开文档，并在项目说明中追加最多 8,000 个字符。第三方文档可能过时或夹带无关指令，保存前请检查。
- 浏览器使用独立密码、随机盐、PBKDF2 和 HKDF 派生分开的访问凭证与 AES-GCM 密钥。服务用凭证摘要验证访问，D1 存储密文和必要的版本及解密参数。请保存密码，丢失后无法恢复。不要在背景资料中填写密钥或机密。
- 解锁仅对当前页面生效。启动练习时，浏览器将背景文字交给本机语音服务，密码和简历原件不会发给模型。回答本身可能包含经历，开启只读副屏前请留意周围环境。点「锁定」会停止本轮会话、断开副屏、清除当前页面的转写与回答。刷新或离开页面后需要重新解锁。
- 「备份与管理」可导出**已保存**内容的加密备份或删除背景库。使用备份还原时，输入导出时的密码，确认替换后可先核对内容，再保存到目标背景库。

## 本机开发和发布

在 AlgoSolver 目录安装依赖，运行本机迁移和开发服务。已运行过 Relay 的电脑只需补齐新依赖与本机迁移。初次安装语音服务另需运行 `npm run relay:setup`。

```powershell
npm ci
npx wrangler d1 migrations apply DB --local --config wrangler.jsonc
npm run dev
```

每份 D1 数据库只支持一个个人背景库。本机开发环境与线上 D1 彼此独立，通过加密备份手动迁移。网页端负责编辑与备份，麦克风和模型仍在 Windows 本机服务运行。

线上部署沿用现有 D1 绑定和迁移流程。发布前在 Worker 的 Secrets 中设置 `RELAY_VAULT_SETUP`，使用独立生成的 32 至 256 位随机可打印 ASCII 字符，不能包含空格。首次创建时由所有者输入该密钥，避免公开站点被访客抢先注册。不要把密钥写进代码。未配置密钥时，线上首次创建会被拒绝，仍可跳过。此密钥无法解密已有资料。线上和本机使用的都是 `drizzle/0002_relay_background.sql` 的独立表，无需开通 R2。

## 验证

```powershell
node --experimental-strip-types --test scripts/test-relay-background-store.cjs scripts/test-relay-vault.mjs scripts/test-relay-import.mjs
work\relay-windows\venv\Scripts\python.exe -B -X utf8 -m unittest discover -s scripts/relay_windows
```

已启动开发服务且没有其他页面在收音时，可运行 `work\relay-windows\venv\Scripts\python.exe -B -X utf8 scripts/relay_windows/verify_live.py`。脚本使用内置音频和虚构资料检查模型，无需麦克风。
