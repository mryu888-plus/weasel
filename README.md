# 小狼毫 Weasel（本地 AI 语句流分支）

[![CI](https://github.com/mryu888-plus/weasel/actions/workflows/ci.yml/badge.svg)](https://github.com/mryu888-plus/weasel/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/mryu888-plus/weasel)](https://github.com/mryu888-plus/weasel/releases)
[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](./LICENSE.txt)

本仓库是 [rime/weasel](https://github.com/rime/weasel) 的修改分支。在保留原版小狼毫输入体验的基础上，将本地小模型按需桥接层直接编译进 `WeaselServer.exe`，安装包内预置 [雾凇拼音 (rime-ice)](https://github.com/iDvel/rime-ice) 与语句流长句输入方案，并附带兼容 macOS（鼠须管）和 Linux（`fcitx5-rime` / `ibus-rime`）的同套 Lua 插件与部署脚本。

---

## 设计取舍

1. **常规打字不走大模型**
   拼音输入对按键响应的要求在毫秒级，常驻数 GB 的模型也会长期占用显卡显存。因此日常输入完全由 `librime` + 雾凇词库 + 万象 N-gram 语法模型（`wanxiang-lts-zh-hans.gram`）完成，延迟 `< 1 ms`，显存占用为 `0`。
2. **仅在句末显式触发时按需唤醒 `0.8B` 模型**
   遇到跨逗号长句中的同音错词、邻键误触、中英术语无空格连打，或需要把当前输入直接译成英文 / 转成终端命令时，在句尾连按两下单引号 `''` 触发推理。默认使用 `Qwen3.5-0.8B-Q4_K_M`（磁盘体积约 `508 MB`，推理显存约 `600~700 MB`，耗时约 `250~400 ms`）；闲置超过 `180` 秒后看门狗自动终止 `llama-server`，释放全部显存。
3. **进程内命名管道通信，避免黑框闪烁与离线卡顿**
   在 Rime Lua 中通过 `io.popen` 调外部程序会在 Windows 下弹出控制台窗口并抢走输入框焦点；若改走本地 TCP，当后端未启动时会触发 Windows `WSAECONNREFUSED` 重试，导致输入法卡顿约 2 秒。
   本分支在 `WeaselServer.exe` 内置了两条单向 Win32 命名管道（`\\.\pipe\rime_ai_req` 与 `\\.\pipe\rime_ai_resp`），macOS / Linux 端则采用带时间戳心跳文件的 POSIX FIFO（`/tmp/rime_ai_*`）。服务未配置或模型未下载时，管道可在亚毫秒内快速回退，不阻塞正常选词。
4. **使用双单引号 `''` 而非 `@` 或 `/`**
   输入 `@` 需要按住 `Shift`，容易与左 `Shift` 切换中英文产生误触；输入 `/` 在主流 IDE、编辑器和终端中常会唤出斜杠命令菜单。双单引号 `''` 无需组合键，也不影响单引号隔音分词（如 `xi'an`）。

---

## 功能与用法

默认输入方案为 **雾凇拼音·语句流 (`rime_ice_fluency`)**：空格与数字选词、逗号分句均保留在行内缓冲区中，按回车一次性整段上屏。在尚未上屏的拼音末尾追加以下后缀即可调用对应能力：

| 触发后缀 | 作用 | 输入示例 | 候选结果示例 |
| :--- | :--- | :--- | :--- |
| `''` | 整段同音字与混输纠错（保留逗号分句结构） | `ganjuexianzaihaoyongduole,yingghuiyourxiangyongba''` | `感觉现在好用多了，应该会有人想用吧` |
| `''fy` | 中译英（返回两条英文候选） | `zhegebugyijingxiufule''fy` | `1. This bug has been fixed.`<br>`2. The bug has been resolved.` |
| `''sh` | 生成可执行终端命令（自动读取 `~/.ssh/config` 主机别名） | `lianjiemyboxbingqiekaiqidebugmoshi''sh` | `ssh -v mybox` |
| `''ai` | 简短问答（30 字内结果直接作为候选上屏） | `gitzenmechexiaoshangyicicommit''ai` | `git reset --soft HEAD~1` |

### 预置输入习惯调整

- **锁定纯简体输出**：默认禁用简繁切换快捷键并隐藏简繁状态记忆，避免游戏或快捷键冲突时误切到繁体。如需常规词句模式，可按 `F4` 切换回 `雾凇拼音`。
- **中英文与终端适配**：左 `Shift` 将已输入的英文字母直接上屏并切为英文模式，屏蔽右 `Shift`；`WindowsTerminal.exe`、`powershell.exe`、`pwsh.exe`、`cmd.exe`、`wezterm-gui.exe`、`alacritty.exe` 等终端窗口默认进入英文状态。
- **翻页与外观**：支持 `-` / `=` 与 `,` / `.` 翻页；默认启用横排圆角深色主题（`wechat_dark`）与 `Segoe UI Emoji` 彩色表情字体回退。

---

## 安装

### Windows（原生集成安装包）

无需安装 Python。

1. 从 [Releases](https://github.com/mryu888-plus/weasel/releases) 下载并运行 `weasel-*-installer.exe`。
2. 安装完成后，右键系统托盘或 Windows 任务栏语言栏的小狼毫图标，选择 **`AI 助手` -> `下载本地 AI 模型`**。
   脚本会自动检测本机显卡（NVIDIA 显卡拉取 CUDA 12.4 版 `llama.cpp`，AMD / Intel 显卡拉取 Vulkan 版），并将 `Qwen3.5-0.8B-Q4_K_M.gguf` 与 `wanxiang-lts-zh-hans.gram` 下载至 `%APPDATA%\Rime`（无需管理员权限，支持断点续传与 `hf-mirror.com` 自动回退）。
3. 若设备无独立显卡、不想运行本地模型，可右键托盘选择 **`AI 助手` -> `AI 引擎配置`**，将 `provider` 改为 `"openai_compat"` 并填入兼容接口的 `api_key`。

### macOS 与 Linux

适用于 macOS **鼠须管 (Squirrel)** 以及 Linux **`fcitx5-rime` / `ibus-rime`**，仅依赖系统自带的 `python3`（3.10+ 标准库，无需安装第三方 pip 包）与 `curl`。

克隆仓库或从 [Releases](https://github.com/mryu888-plus/weasel/releases) 下载 `rime-ai-fluency-macos-linux.zip` 后执行：

```bash
# 自动识别 Rime 用户目录，配置雾凇词库、万象语法模型、Apple Metal / Linux Vulkan 版 llama.cpp 及登录自启服务
bash unix/install.sh

# 仅使用云端 API、跳过本地模型下载
bash unix/install.sh --skip-model
```

卸载并恢复安装前备份的配置：

```bash
bash unix/uninstall.sh --restore-backup
```

---

## 配置说明

配置文件位于 `%APPDATA%\Rime\ai_engine\config.json`（macOS 为 `~/Library/Rime/ai_engine/config.json`，Linux 为对应 Rime 用户目录下）。Windows 端修改保存后在下一次触发 `''` 时自动热加载：

```json
{
  "enabled": true,
  "provider": "local",
  "port": 18964,
  "idle_timeout_sec": 180,
  "context_size": 512,
  "gpu_layers": 99,
  "device": "auto",
  "extra_terms": ["myproject", "kubectl", "fastapi"],
  "openai_compat": {
    "api_base": "https://api.deepseek.com/v1",
    "api_key": "",
    "model": "deepseek-chat"
  }
}
```

| 字段 | 说明 |
| :--- | :--- |
| `provider` | `"local"` 使用本地 `llama-server`；`"openai_compat"` 调用远程 OpenAI 兼容接口（本地不占显存）。 |
| `idle_timeout_sec` | 本地模型闲置自动卸载秒数，默认 `180`；设为 `0` 则保持常驻。也可随时通过托盘菜单「立即释放 AI 显存」手动卸载。 |
| `device` | 多显卡设备可显式指定后端设备名（如 `"CUDA0"`、`"Vulkan0"`），默认 `"auto"`。 |
| `extra_terms` | 自定义英文专有名词列表（如内部项目名、主机名），本地动态规划分词器会优先将其保留为英文原词而不拆成拼音。 |
| `openai_compat` | 当 `provider` 为 `"openai_compat"` 时使用的 `api_base`、`api_key` 与 `model`。 |

---

## 可选：本地个人词癖微调（LoRA SFT）

日常输入中，Lua 处理器会在本地 `ai_engine/sft_dataset/raw_events.jsonl` 中记录纠偏样本（采纳的 `''` 候选、取消 AI 候选后 20 秒内重新输入的句子，以及语句流中手动改选过的长句）。以下内容会被直接丢弃不落盘：

- 包含 6 位及以上连续数字的输入或输出（手机号、验证码、证件号、卡号等）；
- URL、邮箱地址，以及包含 `sk-`、`ghp_`、`AKIA` 等常见密钥前缀的文本。

当积累样本超过 8 条（建议 40 条以上）且本机具备 6 GB 以上显存的 NVIDIA 显卡（或 Apple Silicon Mac）及 Python 3.10+ 环境时，可在托盘菜单点击 **`AI 助手` -> `个人习惯微调 (LoRA SFT)`**，或手动运行：

```powershell
# Windows
%APPDATA%\Rime\ai_engine\sft\run_sft.bat

# macOS / Linux
bash ~/.local/share/fcitx5/rime/ai_engine/sft/run_sft.sh
```

脚本会在独立 `.venv` 中对 `Qwen/Qwen3.5-0.8B` 执行 LoRA 微调，合并并量化导出为 `models/Qwen3.5-0.8B-personal-Q4_K_M.gguf`。推理引擎检测到该文件后会自动优先加载。

---

## 相比上游 `rime/weasel` 的主要改动

- **`WeaselServer/WeaselAiEngine.{h,cpp}`**：新增纯 C++17 模块，实现双单向命名管道服务、`llama-server` 子进程托管与空闲显存回收、拼音/英文/`~/.ssh/config` 动态规划混合切分、命令参数槽位提取及基于 `WinHTTP` 的本地/远程补全调用。
- **`WeaselServer/` 与 `WeaselTSF/`**：在系统托盘及 Windows 语言栏右键菜单中加入 `AI 助手` 子菜单，支持 `/ai-download`、`/ai-config`、`/ai-free`、`/ai-sft` 命令行参数；修复覆盖安装时 `/quit` 未等待旧 `WeaselServer.exe` 进程完全退出的问题。
- **`output/data/`、`output/install.nsi` 与 `setup_bundled_ai_data.ps1`**：构建阶段自动拉取并打包 `iDvel/rime-ice` 词库，内置 `rime_ice_fluency` 方案、`wechat_dark` 配色与跨平台 Lua 脚本（`ai_fluency_processor.lua`、`ai_assistant.lua`）。
- **`unix/` 与 `output/ai_engine/`**：提供 macOS / Linux 端基于 POSIX `mkfifo` 的守护进程、一键安装卸载脚本与跨平台 LoRA 微调脚本。

---

## 从源码构建（Windows）

依赖 Visual Studio 2022（含 C++ 桌面开发与 ATL/MFC 组件）、Boost 1.84、NSIS 及 Git Bash。详细环境准备可参考 [INSTALL.md](./INSTALL.md)。

```powershell
# 1. 拉取预编译 librime 开发库
.\get-rime.ps1 -use dev

# 2. 构建基础数据并拉取内置 rime-ice 词库
.\build.bat data

# 3. 编译全部架构并生成 NSIS 安装包（亦可使用 .\xbuild.bat installer）
.\build.bat installer
```

---

## 致谢与许可

- 上游客户端与核心引擎：[rime/weasel](https://github.com/rime/weasel)、[rime/librime](https://github.com/rime/librime)、[hchunhui/librime-lua](https://github.com/hchunhui/librime-lua)、[lotem/librime-octagram](https://github.com/lotem/librime-octagram)
- 词库与语法模型：[iDvel/rime-ice（雾凇拼音）](https://github.com/iDvel/rime-ice)、[amzxyz/rime-wanxiang-data（万象中文语法模型）](https://github.com/amzxyz/rime-wanxiang-data)
- 本地推理与基座模型：[ggml-org/llama.cpp](https://github.com/ggml-org/llama.cpp)、[Qwen/Qwen3.5-0.8B](https://huggingface.co/Qwen/Qwen3.5-0.8B)

本仓库遵循上游 [GNU General Public License v3.0](./LICENSE.txt) 协议开源。
