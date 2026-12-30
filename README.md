# 面试练习 · Algo Solver 与 Relay

运行 `npm ci` 和 `npm run dev`，打开控制台显示的地址。Windows、macOS 和 Cloudflare 使用同一套网页。两个入口都能通过「返回首页」切换练习。

| 地址 | 功能 |
| --- | --- |
| `/` | 选择 Algo Solver 或 Relay |
| `/algo-solver` | 拍照解题、历史记录和双设备配对 |
| `/display` | 接收 Algo Solver 的答案 |
| `/relay` | 系统设计、代码追问、个人经历和小组讨论的英文语音练习 |

## Relay · 英语模拟面试

选择一个场景，播放英文问题，试着用英语回答后点「下一句」。练习页只播放预录语音，不申请麦克风权限，也不调用模型。仅用于模拟练习。

`vendor/relay/` 保存了 [Relay 0.6.7 的源码](https://github.com/UTSGJohnsonSong/relay-mac-beta/tree/54e6ed17946b37fe6da016cd4effd0ca601e70f3)，不含安装包、校验文件和 GitHub 工作流。`app/relay/` 将其中的 `Resources/Practice.html` 适配为独立的浏览器页面。开发和构建时会从仓库内复制语音到 `public/relay/`，无需额外克隆仓库、安装 Xcode 或启动第二个进程。原生收音、实时转写和悬浮提词仍需使用 Mac 客户端。

## Algo Solver · 拍照解题

点 **拍摄** 进入相机页面，横屏对准题面，再点 **开始扫描**。翻页时，助手会把可读的题干、样例、约束和选项接着收录到当前题。选择题收齐后点 **开始解题**；算法题可继续收录编辑器，也可以按题面解题。要开始另一题，在扫描端或展示端点 **下一题**。

题面较远时，点取景框里的 **＋ / －** 调整变焦。设备允许控制摄像头变焦时优先使用设备变焦，否则使用数字放大。自动扫描和手动拍摄都会使用放大后可见的画面。

解答完成后，启用语音时会读出正确选项或逐行朗读 Python 代码。答案一直停留到你点 **下一题**。在 **历史记录** 中可以回看已收录的题目和答案。点扫描顶栏的扬声器可试播或关闭语音。[语音引擎源码与许可证](public/voice/SOURCE.txt)

点击算法题的任一代码行，会从这行开始读到末尾。代码区会跟随播报，将正在朗读的行保持在可见范围内。播报中点另一行会立即跳到新选中的位置。

切换到新题后，已完成的答案可以从右边的 **历史记录** 打开。点 **返回当前题目** 可回到正在扫描的题。点 **结束扫描** 后，已识别题目的解答完成时即可 **下载本场 PDF**。算法题保留 Python 代码、思路和复杂度。选择题保留选项、正确答案和解析。两类题目都包含已识别的题号、题面和摘要。

手机上用 Safari 或 Chrome 打开部署后的 HTTPS 网页，并允许使用摄像头。支持浏览器全屏和方向锁定时，网页会请求横屏全屏。若手机显示旋转提示，请手动横过来。也可以从相册 **选择照片**。

点击 **OpenAI 密钥** 可输入已有的 OpenAI Platform API 密钥。密钥仅在网页打开期间保存在内存中，通过 HTTPS 用于分析请求。开始扫描后，稳定且变化的相机画面会发送给 OpenAI 识别。答案和 PDF 由本机保存，主页保留本设备最近 10 道解答。

## Windows 本地开发

需要 Node.js 22.13 或更新版本。在本目录运行 `npm ci` 安装依赖。首次使用双设备配对前运行 `npx wrangler d1 migrations apply DB --local --config wrangler.jsonc`，再运行 `npm run dev` 打开本地预览。

实时相机先调用 `/api/detect` 识别题面，再调用 `/api/solve-recognized` 按题面生成答案。相册单图使用 `/api/solve`。

## 从 GitHub 部署到 Cloudflare Workers

1. 在 Cloudflare 控制台打开 **D1 SQL Database**，创建 `algosolver-db`，从数据库详情复制 **Database ID**。
2. 打开 **Workers & Pages → Create application → GitHub**，选择 `JunY387/AlgoSolver`。Worker 名称设为 `algosolver`，生产分支选 `main`，根目录保留仓库根目录。
3. 构建命令填 `npm run build`，部署命令填 `npm run deploy`。在**构建变量**中添加 `D1_DATABASE_ID`，值为第一步的 Database ID。应用会以绑定名 `DB` 使用这份数据库。
4. 点 **Save and Deploy**。部署命令会先应用 `drizzle/` 中待执行的数据库迁移，再发布 Worker。构建日志显示成功后，用控制台给出的 HTTPS 地址打开应用。后续推送到 `main` 会触发新构建。

OpenAI 密钥由使用者在网页中输入。若要保持仅自己可访问，请为生产域名启用 Cloudflare Access，允许自己的登录邮箱。
