# Weasel AI / Rime AI Fluency

[中文主页](./README.md)

**A customized Rime build for developers and heavy keyboard users.**

Combines sub-millisecond Chinese typing (`rime-ice` + Wanxiang language model), inline mixed Chinese-English input without toggling `Shift`, and an on-demand local `0.8B` model built into the candidate bar with **`0 MB` of idle GPU memory**.

Available as a native installer for **Windows ([Weasel AI Releases](https://github.com/mryu888-plus/weasel/releases))** and a single-command setup for **macOS (Squirrel with Apple Metal)** and **Linux (fcitx5 / ibus)**.

---

## Key Features

### 01. Mixed Chinese and English Without Mode Switching
Type Pinyin and English terms together in one continuous string, then press `Space` once to commit:

- `xiereadme` -> **`写readme`** / **`写README`**
- `zhegebugzenmexiu` -> **`这个bug怎么修`**
- `wozaiyongClaude` -> **`我在用Claude`**
- `dingqizuosft` -> **`定期做sft`** / **`定期做SFT`**

Type `config.json` or `README.md` and press `Enter` for clean filenames, while `haode.` still commits `好的。` as expected. Terminal windows automatically default to English mode.

### 02. Double-Apostrophe `''`: Fix, Translate, and Generate Commands In-Place
Append `''` to any uncommitted Pinyin input to rewrite it directly inside the candidate menu:

| Input | Candidate Output | Mode |
| :--- | :--- | :--- |
| `wozaibendibunshuleyigexiaomoxing` **`''`** | **`我在本地部署了一个小模型`** | **Sentence Proofreading**: fixes homophones and mistyped keys across a full sentence |
| `zhegebugyijingxiufule` **`''fy`** | **`This bug has been fixed.`**<br>**`The bug has been resolved.`** | **Translation**: Pinyin input to natural English candidates |
| `lianjiemyboxbingqiekaiqidebugmoshi` **`''sh`** | **`ssh -v mybox`** | **Shell Command**: automatically recognizes host aliases from `~/.ssh/config` |
| `gitzenmechexiaoshangyicicommit` **`''ai`** | **`git reset --soft HEAD~1`** | **Quick Answer**: concise command and concept lookups in candidate #1 |

### 03. Local On-Demand Execution, `0 MB` Idle VRAM
- **Everyday typing (95% of use)** runs on local dictionaries and N-gram grammar in `< 1 ms` while the LLM remains off (`0 MB` VRAM).
- **Triggering `''`** wakes `Qwen3.5-0.8B` on CUDA, Apple Metal, or Vulkan (~600 MB peak memory). After 3 minutes of inactivity, the inference process exits and frees all GPU memory.
- Machines without a discrete GPU can set `"provider": "openai_compat"` to use DeepSeek or any OpenAI-compatible endpoint.

### 04. Local Personal Adaptation
Corrections and phrase selections are logged locally on your machine (skipping passwords, API keys, URLs, emails, and 6+ digit numbers). Run the included LoRA fine-tuning script anytime to adapt the `0.8B` model to your personal phrasing and terminology.

---

## Quick Start

- **Windows (Native All-in-One Installer)**: Download **`weasel-*-installer.exe`** from **[Releases](https://github.com/mryu888-plus/weasel/releases)**, install, then right-click the Weasel tray icon -> **`AI Assistant` -> `Download Local AI Model`**.
- **macOS & Linux**:
  ```bash
  bash unix/install.sh
  ```
- **Windows (Plugin for Stock Weasel)**:
  ```powershell
  powershell -ExecutionPolicy Bypass -File .\install.ps1 -EnableTerminalAscii
  ```

## License

[MIT License](./LICENSE) (Standalone Suite) / [GPL-3.0](https://github.com/mryu888-plus/weasel/blob/master/LICENSE.txt) (Weasel AI Fork).
