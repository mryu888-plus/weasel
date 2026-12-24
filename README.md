# 小狼毫 AI 版 · Weasel AI

[![Release](https://img.shields.io/github/v/release/mryu888-plus/weasel?label=Download&color=2ea44f)](https://github.com/mryu888-plus/weasel/releases)
[![CI](https://github.com/mryu888-plus/weasel/actions/workflows/ci.yml/badge.svg)](https://github.com/mryu888-plus/weasel/actions/workflows/ci.yml)
[![Platform](https://img.shields.io/badge/Platform-Windows%20%7C%20macOS%20%7C%20Linux-4c566a)](#下载与安装)
[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](./LICENSE.txt)

[English](./README_EN.md)

**面向开发者与高频键盘用户的定制版小狼毫。**

保留了小狼毫（Rime）干净、无广告、毫秒级响应的底子，内置调好的雾凇拼音词库与深色圆角皮肤，并在候选框里集成了按需加载的本地 `0.8B` 小模型。

中英文连着敲不用切输入法；长句盲打敲错时，连按两下引号 `''` 就能在当前输入框里改好，顺手还能把中文译成英文句子、把自然语言转成终端命令。推理在本地完成，平时不占显存，输入内容也不上传云端。

---

## 核心功能

### 01. 中英文连打，不用来回按 Shift

日常写代码、聊天、写文档时，可以直接把拼音和英文单词连在一起输入，按空格一次上屏：

- `xiereadme` → **`写readme`**（按 `2` 选 **`写README`**）
- `zhegebugzenmexiu` → **`这个bug怎么修`**
- `wozaiyongClaude` → **`我在用Claude`**
- `dingqizuosft` → **`定期做sft`** / **`定期做SFT`**
- `taislople` → **`太slop了`**

输入 `config.json`、`README.md` 按回车原样输出文件名；输入中文 `haode.` 正常输出句号 `好的。`。切入终端窗口自动变为英文模式，回到普通窗口恢复中文。

---

### 02. 两下引号 `''`：原地改错、翻译、写命令

无需切换窗口或复制粘贴。在尚未上屏的拼音末尾连敲两下单引号 **`''`**，直接在候选栏生成结果：

| 输入内容 | 候选输出 | 用途 |
| :--- | :--- | :--- |
| `wozaibendibunshuleyigexiaomoxing` **`''`** | **`我在本地部署了一个小模型`** | **整句纠错**：修正长句盲打时的同音错字与邻键误触 |
| `zhegebugyijingxiufule` **`''fy`** | **`This bug has been fixed.`**<br>**`The bug has been resolved.`** | **中译英**：敲中文拼音直接给出两句自然英文表达 |
| `lianjiemyboxbingqiekaiqidebugmoshi` **`''sh`** | **`ssh -v mybox`** | **转终端命令**：自动读取本机 `~/.ssh/config` 主机别名与端口参数 |
| `gitzenmechexiaoshangyicicommit` **`''ai`** | **`git reset --soft HEAD~1`** | **简短速查**：常用命令与参数直接在第 1 候选给出 |

---

### 03. 本地按需运行，平时 `0 MB` 显存

日常打字与本地模型分开运行，避免长期占用显卡资源：

- **日常打字（95% 的时间）**：由雾凇词库与万象语法模型驱动，响应 `< 1 ms`，模型不启动，显存占用为 `0 MB`。
- **触发 `''` 时**：本地 `Qwen3.5-0.8B` 按需加载，峰值显存约 **`600 MB`**；闲置满 3 分钟后自动退出进程并释放显存，不影响游戏、训练或渲染任务。
- **支持云端兼容接口**：无独显的轻薄本可在配置中切换为 DeepSeek 等 OpenAI 兼容 API，本地同样不占显存。

---

### 04. 本地个人习惯微调

输入法仅在本机记录你平时改选过的词组与纠错结果（自动过滤密码、密钥、网址、邮箱和 6 位以上连续数字，不联网）。

使用一段时间后，右键托盘图标点击 **「个人习惯微调」**，约一两分钟即可在本地训练出贴合个人用词与专业术语的模型，下次唤醒时自动加载。

---

### 05. 开箱调好的手感细节

- **打词取字顺手**：默认采用空格即上屏的现代词句流，打词后按退格可直接删掉末尾单字；也可以按 **`[`** 直接取词首字、按 **`]`** 取词尾字。
- **默认锁定简体**：关闭简繁切换快捷键，避免在游戏或编辑器里误触变成繁体字。
- **深色圆角候选框**：预置横排圆角微信深色配色与彩色 Emoji 字体支持，装好即可直接使用。

---

## 下载与安装

### Windows（一体安装包）

1. 前往 **[Releases 页面](https://github.com/mryu888-plus/weasel/releases)** 下载并运行 **`weasel-*-installer.exe`**（无需安装 Python）。
2. 安装后右键任务栏或托盘中的小狼毫图标 → **`AI 助手`** → **`下载本地 AI 模型`**。
   脚本会自动检测显卡类型（NVIDIA 显卡下载 CUDA 版，AMD / Intel 显卡下载 Vulkan 版）并拉取模型，完成后即可输入 `''` 使用。

### macOS（鼠须管）与 Linux（fcitx5 / ibus）

Apple Silicon（M1 ~ M4）默认启用 Metal 加速，Linux 自动匹配 Vulkan / CUDA。下载 Release 中的 `rime-ai-fluency-macos-linux.zip`（或克隆仓库）后执行：

```bash
bash unix/install.sh
```

---

## 常用设置

右键小狼毫图标 → **`AI 助手`** → **`AI 引擎配置`** 打开 `config.json`：

- **添加自定义英文专有名词**：在 `"extra_terms": ["myproject", "prodbox"]` 中填入项目名或主机代号，中英混输时会原样保留，不会拆成拼音。
- **切换远程 API（免下载本地模型）**：将 `"provider"` 改为 `"openai_compat"` 并填入 `"api_key"`（默认已配置 DeepSeek 接口地址，也可改为其他兼容地址），保存后生效。
- **手动释放显存**：右键托盘 → **`AI 助手`** → **`立即释放 AI 显存`**。

---

## 致谢与协议

基于以下开源项目构建：[Rime / 小狼毫](https://github.com/rime/weasel) · [雾凇拼音 (rime-ice)](https://github.com/iDvel/rime-ice) · [万象中文语法模型](https://github.com/amzxyz/rime-wanxiang-data) · [llama.cpp](https://github.com/ggml-org/llama.cpp) · [Qwen3.5](https://huggingface.co/Qwen/Qwen3.5-0.8B)

本项目遵循 [GPL-3.0](./LICENSE.txt) 协议开源。
