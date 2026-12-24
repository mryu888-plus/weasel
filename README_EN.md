# Weasel AI / Rime AI Fluency

[中文主页](./README.md)

**Rime, rebuilt for people who live on their keyboard.**

Sub-millisecond everyday Chinese typing, effortless mixed Chinese-English input without touching `Shift`, and a local `0.8B` AI assistant built right into your candidate bar—using **`0 MB` of GPU memory** until the exact second you summon it.

Available as a native all-in-one installer for **Windows ([Weasel AI Releases](https://github.com/mryu888-plus/weasel/releases))** and a one-line setup for **macOS (Squirrel + Apple Metal)** and **Linux (fcitx5 / ibus)**.

---

## Why It Feels Different

### 01. Type Chinese and English in One Breath
Stop toggling input modes mid-sentence. Type Pinyin and English words together without spaces—press `Space` once and commit the whole phrase:

- `xiereadme` → **`写readme`** / **`写README`**
- `zhegebugzenmexiu` → **`这个bug怎么修`**
- `wozaiyongClaude` → **`我在用Claude`**
- `dingqizuosft` → **`定期做sft`** / **`定期做SFT`**

Type `config.json` or `README.md` and press `Enter` for clean filenames; type `haode.` and still get `好的。` instantly. Switch into a terminal and it automatically drops into English mode.

### 02. Double-Apostrophe `''` — Proofread, Translate, or Write Shell Commands In-Place
No window switching. No copy-paste. Add `''` at the end of any uncommitted Pinyin line:

| What You Type | What Lands on Screen | Mode |
| :--- | :--- | :--- |
| `wozaibendibunshuleyigexiaomoxing` **`''`** | **`我在本地部署了一个小模型`** | **Full-Sentence Fix**: repairs messy blind-typed Pinyin and homophones in place |
| `zhegebugyijingxiufule` **`''fy`** | **`This bug has been fixed.`**<br>**`The bug has been resolved.`** | **Instant Translation**: Pinyin in, natural English out |
| `lianjiemyboxbingqiekaiqidebugmoshi` **`''sh`** | **`ssh -v mybox`** | **Natural Language to CLI**: reads your `~/.ssh/config` host aliases automatically |
| `gitzenmechexiaoshangyicicommit` **`''ai`** | **`git reset --soft HEAD~1`** | **Quick Lookup**: answers land directly in candidate #1 |

### 03. 100% Local, `0 MB` Idle VRAM
- **95% of your typing** runs purely on `rime-ice` + the Wanxiang language model in `< 1 ms`. The LLM stays completely off.
- **When you hit `''`**, `Qwen3.5-0.8B` wakes up on CUDA, Apple Metal, or Vulkan (~600 MB peak memory), answers in a fraction of a second, and unloads back to **`0 MB`** after 3 minutes of idle time.
- On ultrabooks without a discrete GPU, switch `"provider"` to `"openai_compat"` to use DeepSeek or any OpenAI-compatible API.

### 04. Learns Your Vocabulary Privately
Correction preferences stay strictly on your machine (automatically skipping passwords, API keys, URLs, emails, and long digit sequences). Run a 2-minute local LoRA fine-tune anytime to build a personalized model tailored to your habits and jargon.

---

## Get Started in 30 Seconds

- **Windows (All-in-One Native Installer)**: Download **`weasel-*-installer.exe`** from **[Releases](https://github.com/mryu888-plus/weasel/releases)** → right-click the Weasel tray icon → **`AI Assistant` → `Download Local AI Model`**.
- **macOS & Linux**:
  ```bash
  bash unix/install.sh
  ```
- **Windows (Plugin on top of stock Weasel)**:
  ```powershell
  powershell -ExecutionPolicy Bypass -File .\install.ps1 -EnableTerminalAscii
  ```

## License

[MIT License](./LICENSE) (Standalone Suite) / [GPL-3.0](https://github.com/mryu888-plus/weasel/blob/master/LICENSE.txt) (Weasel AI Fork).
