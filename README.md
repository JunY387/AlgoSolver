# 面试练习 · Algo Solver 与 Relay

运行 `npm ci` 和 `npm run dev`，打开控制台显示的地址。Windows、macOS 和 Cloudflare 使用同一套网页。两个入口都能通过「返回首页」切换练习。

| 地址 | 功能 |
| --- | --- |
| `/` | 选择 Algo Solver 或 Relay |
| `/algo-solver` | 拍照解题、历史记录和双设备配对 |
| `/display` | 接收 Algo Solver 的答案 |
| `/relay` | Windows 本机实时练习和英文语音题库 |

## Relay · Windows 本机实时练习

首次安装需要 64 位 Python 3.10 和 Node.js 22.13 或更高版本。在 AlgoSolver 目录中运行以下命令。已有 Node 依赖可以跳过第一步。

```powershell
npm ci
npm run relay:setup
npm run dev
```

安装脚本会在 `work/relay-windows/venv` 创建独立环境，在 Hugging Face 的本机缓存中准备 Whisper large-v3-turbo 和 Qwen3-4B-Instruct-2507。两个模型共约 9.7 GB，另需为 Python 依赖预留空间。建议使用 16 GB 显存的 NVIDIA 显卡。没有 CUDA 时改用 CPU，内存占用和延迟会增加。

日常只需运行 `npm run dev`，再打开 [Relay](http://127.0.0.1:5173/relay)。网页使用 5173 端口，本机语音服务只监听 127.0.0.1 的 8766 端口。停止开发服务器也会结束本机服务。

1. **样例测试** 会将一段内置英语语音按原速送入转写和回答流程，无需打开音频设备。
2. **系统声音** 选择实际播放语音的 Windows 输出设备，会收录该设备上所有应用的声音。需要练习口述问题时选择 **麦克风**。更换设备后用「刷新设备」重新选择。
3. 设置转写和回答语言，点击 **开始收音**。首次加载模型需要几秒，等到「正在收音」再开始说话。转写按停顿分段。提问和追问会自动触发回答，也可在收音时点击未识别为问题的句子。
4. 点击 **停止收音** 或离开页面即可结束。页面保留本轮最近 80 句，点击「清空记录」、开始下一轮或刷新可清除。服务不保存录音、转写和回答文件，空闲约两分钟后释放模型。

只用于模拟面试，收音前请取得参与者同意。模型在本机运行，不需要 API 密钥。实时功能只在本机开发地址启用。其他地址仍可打开 **语音题库**，练习系统设计、代码追问、个人经历和小组讨论。

`vendor/relay/` 保存了 [Relay 0.6.7 的源码](https://github.com/UTSGJohnsonSong/relay-mac-beta/tree/54e6ed17946b37fe6da016cd4effd0ca601e70f3)。`app/relay/` 包含网页界面，`scripts/relay_windows/` 通过 WASAPI 采集声音、调用模型，并复用原版题库。运行离线单测可用 `work\relay-windows\venv\Scripts\python.exe -B -m unittest discover -s scripts/relay_windows`。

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
