# 字幕工坊

批量给视频生成与视频同名的 `.srt` 字幕，两条识别链路任选：

- **本地 Whisper**：复用 PotPlayer 里的 `ggml-small.bin` 模型，whisper.cpp 本地推理，完全离线、不花钱。
- **百炼云 ASR**：默认使用 `qwen-audio-3.1-asr-flash-filetrans`，整段长音频异步识别，中文标点与时间戳更规整；保留 `qwen-audio-3.1-asr-flash` 处理短音频。

界面为扁平化风格（WPF），支持拖放、文件夹批量、多文件并发、实时进度、取消。

## 界面预览

| 主界面（拖放 + 批量列表） | 设置面板 |
|:---:|:---:|
| ![主界面](docs/screenshots/main.png) | ![设置](docs/screenshots/settings.png) |

主界面支持视频拖放、文件夹批量、本地 Whisper / 百炼云 ASR 双链路切换、实时进度与取消；设置面板中 API Key 与 OSS 密钥均为密码框（DPAPI 加密仅存本机）。

> **依赖说明**：本仓库不含 whisper.cpp 可执行文件与模型，也不含 ffmpeg。请按下方「依赖」一节自行放置：`bin\whisper\`（本地推理引擎）、`bin\whisper-vulkan\`（GPU 引擎，可选）、`bin\ffmpeg\`（或安装 ffmpeg 到 PATH）。API Key 与 OSS AccessKeySecret 由你在界面中填写，程序用 Windows DPAPI 加密后仅保存在本机 `config.json`，不随仓库分发。

## 快速开始

1. 双击 `启动.cmd`（优先 pwsh 7，回退 Windows PowerShell 5.1）。
2. 把视频拖进顶部虚线框，或点「添加文件 / 添加文件夹」。
3. 右上角选择 `本地 Whisper` 或 `百炼云 ASR`。
4. 点「开始生成」。字幕写在**视频同目录、同名**：`视频.mp4 → 视频.srt`。

双击列表某一行，可直接在资源管理器中定位该视频。

## 并发处理

一次可以扔进几十个视频，程序会同时跑多个识别任务：

- **并发任务数**：默认 0 = 自动，按 `min(6, 核心数/4, 内存GB/2.5, 文件数)` 计算。
- **每任务线程数**：默认 0 = 自动，按 `核心数 / 并发数` 均分。
- 两者都能在设置里手动指定。实测 4 个短视频：串行 19.8s → 4 并发 12.6s；视频越长，提速越接近线性。
- 每个并发任务都有独立临时目录与日志，界面状态栏显示「已完成 X/N · 并发 C · 每任务 T 线程」。
- 点「取消」会连同所有子进程一起结束。

## 繁转简

whisper 的中文输出默认是繁体，程序内置 OpenCC 字表 + 词组表做转换：

- 设置里勾选「中文自动繁转简」（默认开启）后，本地与云端两条链路 **都会** 输出简体。
- 已存在同名 `.srt` 且勾了「跳过」时，会顺手把旧字幕就地转成简体。
- 工具条上的 **「繁转简字幕」** 按钮：选一个文件夹，把它（含子文件夹）里所有 `.srt` 一次性转简体。

## 设置

点右下角「设置」：

| 项 | 说明 |
| --- | --- |
| 模型文件 | 默认 `C:\Program Files\DAUM\PotPlayer\Module\Whisper\ggml-small.bin`（PotPlayer 安装目录），可换其他 ggml `.bin`（base/small/medium） |
| 语言 | 中文 / 英语 / 日语 / 韩语 / 自动检测 |
| 线程数 | 0 = 自动，按并发数均分核心；也可手动指定 |
| 并发任务 | 0 = 自动（最多 6）；可手动指定同时处理几个视频 |
| 单行最多字数 | 一条字幕最多多少字，默认 18 |
| 中文自动繁转简 | whisper 中文输出常为繁体，开启后用 OpenCC 字表 + 词组表转简体 |
| 已存在同名 .srt 时跳过 | 批量重跑时避免覆盖；开启时旧字幕仍会被转成简体 |
| API Key | 百炼控制台创建的 `sk-` 密钥，仅保存在本机（DPAPI 加密） |
| 模型 / 接口地址 | 默认 `qwen-audio-3.1-asr-flash-filetrans`；长短音频接口分别配置 |
| 分片时长 | 仅 `asr-flash` 使用，默认 4 分钟；filetrans 整段识别，不切片 |
| OSS 配置 | filetrans 必需：Endpoint、Bucket、AccessKeyId、AccessKeySecret、临时目录前缀 |
| 删除 OSS 临时音频 | 默认开启，识别结束后自动删除中转 MP3 |

### filetrans 的 OSS 中转

1. 本地用 ffmpeg 抽取单声道 16kHz、48kbps MP3，**不上传原视频**。
2. 上传 MP3 到 OSS 的 `subtitle-temp/日期/` 下，生成 6 小时有效的私有签名 URL。
3. 提交 filetrans 异步任务，每 3 秒查询一次，完成后立即下载识别 JSON。
4. 根据句级与词级时间戳生成 SRT，最后删除 OSS 临时音频；本地临时音频也会删除。

API Key 与 OSS AccessKeySecret 均用 Windows DPAPI 加密后写入 `config.json`（仅当前 Windows 用户可解密），不会明文落盘；跑云端任务时生成的临时配置与音频用完即删。

## 目录结构

```
字幕工坊/
├─ 字幕工坊.ps1        主界面
├─ 启动.cmd            启动脚本（优先 pwsh 7，回退 Windows PowerShell）
├─ config.json         配置（首次保存设置后生成，含 DPAPI 密文，不入库）
├─ 字幕工坊.ico
├─ core/
│  ├─ engine.ps1       识别引擎（本地 / 百炼、SRT 生成、繁简转换）
│  ├─ filetrans.ps1    OSS 签名上传、filetrans 异步轮询与结果解析
│  ├─ worker.ps1       并发调度器（进程池 + 日志汇总）
│  └─ convert-one.ps1  单个视频的子任务
├─ bin/whisper/        [自备] whisper.cpp 的 whisper-cli.exe 与依赖 DLL
├─ bin/whisper-vulkan/ [自备，可选] GPU 版 whisper 引擎（main64.exe + whisper64.dll）
├─ data/TSCharacters.txt   OpenCC 繁→简 字表（Apache-2.0）
├─ data/TSPhrases.txt      OpenCC 繁→简 词组表（Apache-2.0）
└─ logs/               运行日志（不入库）
```

## 依赖

- Windows 10/11，PowerShell 7 或 Windows PowerShell 5.1（脚本已带 BOM，两者均可）
- ffmpeg：自动在 `bin\ffmpeg\`、PATH、WinGet 目录中查找
- 本地模式：whisper.cpp 的 `whisper-cli.exe` 放入 `bin\whisper\`（配套 `ggml.dll`、`ggml-base.dll`、`ggml-cpu.dll`、`whisper.dll`、`SDL2.dll`），以及一个 ggml 模型 `.bin`（可在设置里指定，或直接用 PotPlayer 的 `ggml-small.bin`）
- 云端模式：可访问 `dashscope.aliyuncs.com`，并有有效 API Key；filetrans 还需要同地域可写的 OSS Bucket

## 常见问题

**提示“未找到 ffmpeg”**：把 `ffmpeg.exe` 放进 `bin\ffmpeg\`，或加入 PATH。

**提示“未找到 whisper”**：把 whisper.cpp 的 `whisper-cli.exe` 与依赖 DLL 放进 `bin\whisper\`；GPU 版放 `bin\whisper-vulkan\`。

**本地识别很慢**：小模型在 20 核 CPU 上约 0.1~0.3 倍速；想更快可换 `ggml-base.bin`、把「并发任务」调到 4~6，或改用云端模式。

**云端报 401 / InvalidApiKey**：Key 错误或未开通百炼模型服务；到百炼控制台确认后重新填写。

**云端报体积超限**：把“分片时长”调小（如 5 分钟）。

**输出仍是繁体**：确认设置里「中文自动繁转简」为开启；若视频目录里已有旧的同名 `.srt`，直接点工具条「繁转简字幕」批量转换。

**字幕时间轴整体偏移**：多为视频音轨起始偏移导致，可在播放器里做 ±0.2s 微调。

## GPU 加速（Vulkan，可选）

把 PotPlayer 的 Vulkan 版 whisper 引擎（`main64.exe` + `whisper64.dll`）放入 `bin\whisper-vulkan\`，设置里勾选“使用 GPU”即启用。

- **实测**（RTX 3060 Laptop 6GB）：13 秒音频 CPU 约 5 秒，GPU 约 1.5 秒；**首次运行有约 17 秒着色器编译**，之后消失。
- **显存门槛**：程序启动识别前会查空闲显存，**低于 3GB 自动改用 CPU**。原因是显存不足时 Vulkan 后端会逐算子回退 CPU，一条 30 秒音频能拖到 6 分钟，比纯 CPU 还慢。
- CPU 本身也不慢：20 线程约 **4.5 倍速**（69 秒音频 15 秒出字幕），日常批量够用。

## 许可

- 本项目代码：MIT（见 LICENSE）
- `data/TSCharacters.txt`、`data/TSPhrases.txt`：来自 OpenCC，**Apache-2.0**
- whisper.cpp：MIT；whisper 模型与引擎二进制版权归其各自作者，本仓库不随附，请自行获取有合法使用权的版本
