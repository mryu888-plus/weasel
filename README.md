【小狼毫 · 原生 AI 语句流版】Weasel AI Fluency Edition
=====================================================

[![CI Build](https://github.com/mryu888-plus/weasel/actions/workflows/ci.yml/badge.svg)](https://github.com/mryu888-plus/weasel/actions/workflows/ci.yml)
[![Latest Release](https://img.shields.io/github/v/release/mryu888-plus/weasel?include_prereleases)](https://github.com/mryu888-plus/weasel/releases)

> 基于官方 [rime/weasel](https://github.com/rime/weasel) 深度集成 **纯 C++17 原生 AI 引擎 (`WeaselAiEngine`)**、**雾凇拼音 (`rime-ice`) 纯简体词库**、**跨逗号语句流上下文缓冲** 与 **个人习惯 LoRA SFT 微调飞轮**。
>
> **零 Python 运行时依赖 · 闲置 `0 MB` 显存 · 唤醒仅需 `~600 MB` 显存 · 零黑框闪烁 · 100% 纯本地零隐私上传**

### ✨ 集成版核心特性

1. **纯 C++ 原生内置 AI 引擎（集成于 `WeaselServer.exe`）**
   - 无需安装 Python！`WeaselServer.exe` 原生内置双单向 Win32 命名管道服务（`\\.\pipe\rime_ai_req` / `rime_ai_resp`）、基于动态规划（DP）的中英/拼音混合分词器、`~/.ssh/config` 主机别名与 CLI 概念槽位提取器，以及基于 `WinHTTP` 的本地 `llama-server` / 云端 OpenAI 兼容 API 双模客户端。
   - **真·按需显存管理**：日常打字 `0 MB` 显存占用；敲击 `''` 触发 AI 时毫秒级唤醒本地 `Qwen3.5-0.8B-Q4_K_M`（峰值仅 `~600 MB` 显存），闲置 180 秒看门狗自动终止推理进程释放回 **`0 MB` 显存**。
2. **开箱即用内置「雾凇拼音·语句流」与微信深色圆角皮肤**
   - 安装包直接内置 `rime-ice` 全套简体词库、`rime_ice_fluency` 跨逗号长句缓冲方案、纯净简体锁定（防误触繁体）、终端自动英文模式以及 Win11 圆角微信深色主题 + 彩色 Emoji。
3. **双单引号 `''` 全场景生产力触发（免按 Shift，零斜杠菜单冲突）**
   - **`整段拼音''`**：跨逗号整段同音错字/按键误触智能纠错（如 `ganjuexianzaihaoyongduole,yingghuiyourxiangyongba''` -> `感觉现在好用多了，应该会有人想用吧`）
   - **`整段拼音''fy`**：地道中译英（一次给出 2 种地道英文表达）
   - **`整段拼音''sh`**：终端命令生成（自动感知 `~/.ssh/config` 别名与端口参数，如 `lianjiemyboxbingqiekaiqidebugmoshi''sh` -> `ssh -v mybox`）
   - **`整段拼音''ai`**：30 字内极速微问答直接上屏
4. **系统托盘 & Win11 语言栏右键「AI 助手」菜单**
   - 右键小狼毫图标即可点击：**下载本地 AI 模型**（自动识别 NVIDIA CUDA / AMD&Intel Vulkan 下载 `llama.cpp` + `Qwen3.5-0.8B` + 万象语法模型）、**AI 引擎配置**（`config.json` 本地/DeepSeek API 切换）、**立即释放 AI 显存**、**个人习惯微调 (LoRA SFT)**。
5. **跨平台全桌面支持（Windows + macOS 鼠须管 + Linux fcitx5/ibus）**
   - **Windows**：直接从 [Releases](https://github.com/mryu888-plus/weasel/releases) 下载安装 `weasel-*-installer.exe`（纯 C++ 原生内置，零 Python 依赖）。
   - **macOS (Apple Silicon Metal / Intel) & Linux (fcitx5-rime / ibus-rime)**：克隆本仓库或下载 Release 中的 `rime-ai-fluency-macos-linux.zip`，一行命令完成鼠须管/fcitx5 部署、POSIX `mkfifo` 零闪烁按需唤醒守护进程（`launchd` / `systemd --user`）及 Metal/Vulkan 模型配置：
     ```bash
     bash unix/install.sh
     ```

---

【小狼毫】輸入法（上游說明）
================

基於 中州韻輸入法引擎／Rime Input Method Engine 等開源技術

式恕堂 版權所無

[![Download](https://img.shields.io/github/v/release/rime/weasel)](https://github.com/rime/weasel/releases/latest)
[![Build status](https://github.com/rime/weasel/actions/workflows/commit-ci.yml/badge.svg)](https://github.com/rime/weasel/actions/workflows/commit-ci.yml)
[![GitHub Tag](https://img.shields.io/github/tag/rime/weasel.svg)](https://github.com/rime/weasel)

授權條款：GPLv3

項目主頁：https://rime.im

您可能還需要 RIME 用於其他操作系統的發行版：

  * ibus-rime、fcitx5-rime 或 fcitx-rime 用於 Linux
  * 【鼠鬚管】用於 macOS （64位）

安裝輸入法
----------

本品適用於 Windows 8.1 ~ Windows 11

初次安裝時，安裝程序將顯示「安裝選項」對話框。

若要將【小狼毫】註冊到繁體中文（臺灣）鍵盤佈局，請在「輸入語言」欄選擇「中文（臺灣）」，再點擊「安裝」按鈕。

安裝完成後，仍可由開始菜單打開「安裝選項」更改輸入語言。

使用輸入法
----------

選取輸入法指示器菜單裏的【中】字樣圖標，開始用小狼毫寫字。

可通過快捷鍵 <kbd>Ctrl+`</kbd> 或 <kbd>F4</kbd> 呼出方案選單、切換輸入方式。

定製輸入法
----------

通過 開始菜單 » 小狼毫輸入法 訪問設定工具及常用位置。

用戶詞庫、配置文件位於 `%AppData%\Rime`，可通過菜單中的「用戶文件夾」打開。高水平玩家調教 Rime 輸入法常會用到。

修改詞庫、配置文件後，須「重新部署」方可生效。

定製 Rime 的方法，請參考 Wiki [《定製指南》](https://github.com/rime/home/wiki/CustomizationGuide)。如需定製 Weasel 獨有的樣式和行為，請參考本倉庫 [Wiki 頁面](https://github.com/rime/weasel/wiki)。

致謝
----

### 輸入方案設計：

  * 【朙月拼音】系列及【八股文】詞典
    - 部分數據來源於 CC-CEDICT、Android 拼音、新酷音、opencc 等開源項目
    - 維護者：佛振、瑾昀
  * 【注音／地球拼音】
    - 維護者：佛振、瑾昀
  * 【倉頡五代】
    - 發明人：朱邦復先生
    - 碼表源自 www.chinesecj.com
    - 構詞碼表作者：惜緣

  【五笔】【粵拼】【上海／蘇州吳語】【中古漢語拼音】【國際音標】等衆多方案
  不再以安裝包預裝形式提供。可由 <https://github.com/rime/plum> 下載安裝。

### 程序設計：

  * [佛振](https://github.com/lotem)
  * [鄒旭](https://github.com/zouxu09)
  * [Xiangyan Sun](https://github.com/wishstudio)
  * [Prcuvu](https://github.com/Prcuvu)
  * [nameoverflow](https://github.com/nameoverflow)
  * [fxliang](https://github.com/fxliang)
  * [Azuk 443](https://github.com/determ1ne)

  查看更多 [代碼貢獻者](https://github.com/rime/weasel/graphs/contributors)

### 美術：

  * 圖標設計／[Patricivs](https://github.com/Patricivs)
  * 配色方案／Aben、P1461、Patricivs、skoj、佛振、五磅兔

### 本品引用了以下開源軟件：

  * [Boost C++ Libraries](http://www.boost.org/) (Boost Software License)
  * [curl](https://curl.haxx.se/) (MIT/X derivate license)
  * [google-glog](https://github.com/google/glog) (BSD 3-Clause License)
  * [Google Test](https://github.com/google/googletest) (BSD 3-Clause License)
  * [LevelDB](https://github.com/google/leveldb) (BSD 3-Clause License)
  * [librime](https://github.com/rime/librime) (BSD 3-Clause License)
  * [marisa-trie](https://github.com/s-yata/marisa-trie) (BSD 2-Clause License, LGPL 2.1)
  * [OpenCC / 開放中文轉換](https://github.com/BYVoid/OpenCC) (Apache License 2.0)
  * [plum](https://github.com/rime/plum) (GNU Lesser General Public License v3.0)
  * [WinSparkle](https://github.com/vslavik/winsparkle) (MIT License)
  * [yaml-cpp](https://github.com/jbeder/yaml-cpp) (MIT License)
  * [7-Zip](https://www.7-zip.org) (GNU LGPLv2.1+ with unRAR restriction)

問題與反饋
----------

發現程序有 bug，請到 GitHub 反饋
<https://github.com/rime/weasel/issues>

歡迎提交 pull request
<https://github.com/rime/weasel/pulls>

Rime 輸入法（不限於 Windows 平臺）功能、使用方法與配置相關的問題，請反饋到
<https://github.com/rime/home/issues>

聯繫方式
--------

技術交流，歡迎光臨 [Rime 代碼之家](https://github.com/rime/home)，或致信 Rime 開發者 <rimeime@gmail.com>

謝謝！
