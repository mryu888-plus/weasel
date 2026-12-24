# 小狼毫 AI 版 · Weasel AI

[![Release](https://img.shields.io/github/v/release/mryu888-plus/weasel?label=Download&color=2ea44f)](https://github.com/mryu888-plus/weasel/releases)
[![CI](https://github.com/mryu888-plus/weasel/actions/workflows/ci.yml/badge.svg)](https://github.com/mryu888-plus/weasel/actions/workflows/ci.yml)
[![Platform](https://img.shields.io/badge/Platform-Windows%20%7C%20macOS%20%7C%20Linux-4c566a)](#立即体验)
[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](./LICENSE.txt)

[English](./README_EN.md)

**为重度键盘用户和开发者重新打磨的输入法。**

它保留了小狼毫（Rime）干净、零广告、毫秒级响应的底子，装好即自带调教完毕的雾凇词库与深色圆角皮肤；同时把一颗 **平时占 `0 MB` 显存、随叫随到的本地大模型** 直接融进了候选框里。

中英文连着敲不用切输入法，长句盲打敲歪了连按两下引号 `''` 当场改好，顺手还能把中文直译成地道英文、把一句人话变成终端命令。所有输入都在你自己的电脑上完成，没有任何一个按键会上传云端。

---

## 五个让你回不去的输入瞬间

### 01. 中英文混着敲，手指不用再去够 Shift

聊天、写文档、提 PR 时，中英文穿插是常态。现在你可以直接一口气把拼音和英文连在一起敲，按空格直出：

- `xiereadme` → **`写readme`**（按 `2` 可选 **`写README`**）
- `zhegebugzenmexiu` → **`这个bug怎么修`**
- `wozaiyongClaude` → **`我在用Claude`**
- `dingqizuosft` → **`定期做sft`** / **`定期做SFT`**
- `taislople` → **`太slop了`**

敲文件名 `config.json`、`README.md` 按回车原样出英文；敲完中文按 `haode.` 照常出中文句号 `好的。`。切进终端窗口自动切为英文模式，切回聊天软件继续打中文。

---

### 02. 两下引号 `''`，候选框就是你的改稿员、翻译官和命令行助手

不用切出当前窗口，也不用复制粘贴。在还没上屏的拼音末尾连敲两下单引号 **`''`**，输入法直接原地完成改写：

| 你敲下的内容 | 按下空格直接上屏 | 场景 |
| :--- | :--- | :--- |
| `wozaibendibunshuleyigexiaomoxing` **`''`** | **`我在本地部署了一个小模型`** | **整句智能纠错**：盲打手滑、同音错字，一整句当场还原 |
| `zhegebugyijingxiufule` **`''fy`** | **`This bug has been fixed.`**<br>**`The bug has been resolved.`** | **随手地道译英**：中文拼音进，地道英文出，一次给两种表达 |
| `lianjiemyboxbingqiekaiqidebugmoshi` **`''sh`** | **`ssh -v mybox`** | **人话转终端命令**：自动感知你本机的 `~/.ssh/config` 主机别名与端口参数 |
| `gitzenmechexiaoshangyicicommit` **`''ai`** | **`git reset --soft HEAD~1`** | **一句话速查**：忘记参数不用切浏览器搜，答案直接躺在第 1 候选 |

---

### 03. 纯本地运行，平时 `0 MB` 显存，打游戏跑训练完全无感

大多数人不敢在本地开 AI 输入法，是因为不想让显卡常年背着几个 G 的显存包袱。

小狼毫 AI 版把日常打字和大模型彻底分开：
- **平时打字（95% 的时间）**：由本地雾凇词库 + 万象语法模型驱动，响应 `< 1 ms`，**大模型完全不启动，显存占用 `0 MB`**。
- **敲下 `''` 的一瞬间**：本地 `Qwen3.5-0.8B` 瞬时唤醒，峰值显存仅约 **`600 MB`**，零点几秒给出候选；停手闲置 3 分钟后自动退出并把显存彻底还给系统。
- **没有独显也能用**：轻薄本或核显机器可在配置里一键切到 DeepSeek 等任意 OpenAI 兼容接口，同样零显存占用。

---

### 04. 越用越懂你：在本地练出只属于你的专属小模型

每个人都有自己的口头禅、缩写和行业黑话。

输入法只会在你本机悄悄记下你改选过的词组和纠错偏好（自动跳过任何密码、密钥、网址、邮箱和长数字串，绝不联网）。当你用了一阵子，右键托盘点一下 **「个人习惯微调」**，只需一两分钟就能在本地微调出一版更懂你词癖的专属模型，下次唤醒自动生效。

---

### 05. 把那些折腾人的手感细节，一次全部调顺

不用再看几万字的 Rime 配置教程，装上就是最顺手的状态：
- **打词取字零阻力**：空格即刻上屏，打词后按退格删尾字完全符合直觉；更可以直接按 **`[`** 只取首字、按 **`]`** 只取尾字。
- **彻底锁死纯简体**：告别打游戏或按错快捷键时突然吐出繁体字的崩溃瞬间。
- **现代深色圆角外观**：预置横排圆角微信深色皮肤与彩色 Emoji 渲染，干净克制，不辣眼睛。

---

## 立即体验

### Windows（一键安装包，无需配置环境）

1. 前往 **[Releases 下载页](https://github.com/mryu888-plus/weasel/releases)** 下载并安装 **`weasel-*-installer.exe`**（无需安装 Python，开箱即用）。
2. 右键任务栏或托盘里的小狼毫图标 → **`AI 助手`** → **`下载本地 AI 模型`**。
   程序会自动识别你的显卡（NVIDIA 自动匹配 CUDA 加速，AMD / Intel 自动匹配 Vulkan 加速）并拉取模型，下载完成即可直接开敲 `''`。

### macOS（鼠须管）与 Linux（fcitx5 / ibus）

Apple Silicon（M1 ~ M4）原生启用 **Metal 统一内存加速**，Linux 自动匹配 Vulkan / CUDA。下载 Release 中的 `rime-ai-fluency-macos-linux.zip`（或克隆本仓库）后执行一行命令：

```bash
bash unix/install.sh
```

---

## 个性化微调（按需）

右键小狼毫图标 → **`AI 助手`** → **`AI 引擎配置`** 即可打开配置文件：

- **添加你的专属英文词汇**：在 `"extra_terms": ["myproject", "prodbox"]` 里填上你的项目名或内部代号，中英混输时永远原样保留，绝不误拆成拼音。
- **切换云端 API（免下载本地模型）**：将 `"provider"` 改为 `"openai_compat"`，填上 `"api_key"`（默认已配好 DeepSeek 地址，也支持任意兼容接口），保存即刻生效。
- **立刻腾出全部显存**：右键托盘 → **`AI 助手`** → **`立即释放 AI 显存`**，一键清零。

---

## 致谢与开源协议

站在优秀开源项目的肩膀上构建：[Rime / 小狼毫](https://github.com/rime/weasel) · [雾凇拼音 (rime-ice)](https://github.com/iDvel/rime-ice) · [万象中文语法模型](https://github.com/amzxyz/rime-wanxiang-data) · [llama.cpp](https://github.com/ggml-org/llama.cpp) · [Qwen3.5](https://huggingface.co/Qwen/Qwen3.5-0.8B)

本项目基于 [GPL-3.0](./LICENSE.txt) 协议完全开源。
