# 简记会议 · JianJi Meeting

在 Apple 芯片 Mac 上，边开会边看带时间戳的文字稿，结束后得到一份包含决定、待办和待确认事项的中文纪要。语音识别、发言人分组和摘要生成都在本机运行。

[使用说明](docs/usage.md) · [从源码构建](#从源码构建) · [回归测试](regression/README.md) · [历史版本](#历史版本)

![简记会议待机界面。左侧显示文字稿，右侧显示纪要，右上角手动开始会议。](docs/ready.png)

## 使用方式

1. **选择声音来源。** 默认收听腾讯会议和独立麦克风，也可选择所有系统声音，或在同一房间使用「仅麦克风（多人）」。
2. **手动开始。** 告知参会人并取得同意后，点「开始会议」。在腾讯会议中静音时，简记的麦克风仍可独立收音。可在简记里关麦或暂停。
3. **校对发言。** 点击铅笔修改文字和发言人。外放时，1.4 会比较两路的时间、内容和声音变化，合并疑似回声。点「已合并」可在本场内复核和还原。
4. **按需录屏。** 可录单个窗口或整个显示器，中途可切换。共享演示时，请直接选中演示窗口或共享的显示器。简记不会自动跟随腾讯会议的共享目标。
5. **结束并整理。** 在「打开记录文件夹」中查看文字稿、Markdown 纪要和可选的 MP4。请核对姓名、日期、数字及任务归属。

> 1.4 的去重作用于文字稿和纪要。MP4 仍混合已开启的声音来源。重叠讲话、短句或噪声可能造成漏合并、误合并或分组错误。需要还原时请在退出或新建会议前操作。

## 从源码构建

需要 Apple 芯片 Mac、macOS 26 或更高版本、Xcode 27 工具链、Python 3.9+ 和 Git。请预留至少 6 GB 可用空间。首次构建会从 GitHub Releases 和 ModelScope 获取约 2 GB 依赖。请先查看[组件来源及许可](Source/licenses/)。

```bash
git clone https://github.com/GHub10086/JianJi-Meeting.git
cd JianJi-Meeting
python3 scripts/build.py
```

构建脚本校验 [7 个依赖文件的 SHA-256](scripts/dependencies.json)，编译 Swift 源码，并对应用做本地临时签名和验证。成功后双击 `build/简记会议.app` 即可运行。脚本不会自动安装或启动应用。再次构建前请先移走已有的构建产物。

- 默认缓存目录为 `.cache/`。也可以按清单中的 URL 下载文件，保留原文件名，放到同一目录，再执行 `python3 scripts/build.py --offline --cache /path/to/cache`。
- 校验失败时请检查上游版本和下载是否完整。如果上游文件有更新，请先核对来源及变更。
- 只想阅读代码时可直接查看 [Swift 源码](Source/src/)。`Source/rebuild.sh` 是保留的旧版脚本，仅适用于已有完整应用的情况。

## 数据与权限

打开 1.4 时不会自动开始录音或录屏。转写时按需授予麦克风和系统音频权限，录屏时由 macOS 选择器指定画面。应用运行时无需云端模型或 API 密钥。

文字稿和纪要默认以明文保存到 `~/Documents/简记会议/`，该目录可能随系统的 iCloud 设置同步。只有启用录屏时才将声音写入 MP4。整屏录制会包含通知和其他窗口。提交问题时请用虚构示例，避免上传会议资料、录音、视频或未脱敏的日志。

## 测试与源码

完成构建后，在已解锁的 Mac 图形桌面上运行以下命令。脚本会在本机合成测试语音，打开并录制专用测试窗口，使用实际的语音和摘要模型。测试结果保存在 `regression/run-*/results/cases.csv`。覆盖范围与限制见[测试说明](regression/README.md)。

```bash
bash regression/run.sh
```

| 模块 | 入口 |
| --- | --- |
| 音频输入与语音识别 | [Audio.swift](Source/src/Audio.swift)、[Recognition.swift](Source/src/Recognition.swift) |
| 双路回声判断与会话管理 | [Echo.swift](Source/src/Echo.swift)、[Session.swift](Source/src/Session.swift) |
| 本地纪要与文件保存 | [Summarize.swift](Source/src/Summarize.swift)、[Archive.swift](Source/src/Archive.swift) |
| 窗口捕获与音视频编码 | [ScreenRecorder.swift](Source/src/ScreenRecorder.swift)、[Movie.swift](Source/src/Movie.swift) |
| 生命周期与界面 | [App.swift](Source/src/App.swift)、[Views.swift](Source/src/Views.swift) |

## 历史版本

各标签保留对应版本的应用源码。1.0 至 1.2 打开后会尝试自动收音，建议使用最新版。

| 标签 | 主要变化 |
| --- | --- |
| [v1.4](https://github.com/GHub10086/JianJi-Meeting/tree/v1.4) | 外放回声去重，支持复核与还原 |
| [v1.3](https://github.com/GHub10086/JianJi-Meeting/tree/v1.3) | 手动开始会议，录屏期间切换画面 |
| [v1.2](https://github.com/GHub10086/JianJi-Meeting/tree/v1.2) | 保存失败恢复、会议间音源隔离、摘要输入保护 |
| [v1.1](https://github.com/GHub10086/JianJi-Meeting/tree/v1.1) | 单窗口与整屏录制，导出带音轨的 MP4 |
| [v1.0](https://github.com/GHub10086/JianJi-Meeting/tree/v1.0) | 离线转写、发言人分组和本地纪要 |

## 许可与第三方组件

本项目原创代码及文档采用 [MIT 许可](LICENSE)。[C 接口头文件](Source/src/c-api.h) 来自 sherpa-onnx，保留原版权声明，适用 [Apache-2.0](Source/licenses/sherpa-onnx.txt)。

语音处理使用 sherpa-onnx、ONNX Runtime、Silero VAD、SenseVoiceSmall、pyannote 和 3D-Speaker CAM++。摘要使用 llama.cpp 和 Qwen3-1.7B-GGUF。第三方组件与模型各自适用其原有许可，请参阅[来源与版本](Source/licenses/来源与版本.txt)和[许可文件](Source/licenses/)。仓库不包含预编译应用、模型权重或录音。

简记会议是独立项目，与腾讯会议无官方隶属关系。
