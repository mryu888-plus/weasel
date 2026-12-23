# -*- coding: utf-8 -*-
"""
Rime-AI-Fluency Cross-Platform Named Pipe / POSIX FIFO Daemon
(Windows Win32 Named Pipe & macOS/Linux POSIX mkfifo <-> Local llama-server or OpenAI-compatible API).
- Zero console window flash, zero focus steal, sub-millisecond fallback if offline.
- Lazy on-demand GPU/Metal/Vulkan/CUDA wake-up (~500-700MB for Qwen3.5-0.8B) + automatic idle release.
"""
import atexit
import errno
import http.client
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import threading
import time
import urllib.request

from concept_extractor import extract_concepts

IS_WINDOWS = sys.platform == "win32"
BASE_DIR = os.path.dirname(os.path.abspath(__file__))
CFG_PATH = os.path.join(BASE_DIR, "config.json")


def load_config() -> dict:
    cfg = {
        "provider": "local",
        "port": 18964,
        "idle_timeout_sec": 180,
        "context_size": 512,
        "gpu_layers": 99,
        "device": "auto",
        "extra_terms": [],
        "openai_compat": {
            "api_base": "https://api.deepseek.com/v1",
            "api_key": "",
            "model": "deepseek-chat",
        },
    }
    for p in (CFG_PATH, os.path.join(BASE_DIR, "defaults", "config.json")):
        if os.path.exists(p):
            try:
                with open(p, "r", encoding="utf-8") as f:
                    user_cfg = json.load(f)
                cfg.update(user_cfg)
                break
            except Exception:
                pass
    return cfg


CONFIG = load_config()
LLAMA_PORT = int(CONFIG.get("port", 18964))
LLAMA_URL = f"http://127.0.0.1:{LLAMA_PORT}"
IDLE_TIMEOUT_SEC = int(CONFIG.get("idle_timeout_sec", 180))

MODEL_CANDIDATES = [
    os.path.join(BASE_DIR, "models", "Qwen3.5-0.8B-personal-Q4_K_M.gguf"),
    os.path.join(BASE_DIR, "models", "Qwen3.5-0.8B-Q4_K_M.gguf"),
    os.path.join(BASE_DIR, "models", "Qwen3.5-2B-Q4_K_M.gguf"),
]

STOP_FLAG = os.path.join(BASE_DIR, ".stop_bridge")
LOG_PATH = os.path.join(BASE_DIR, "bridge.log")
CREATE_NO_WINDOW = 0x08000000 if IS_WINDOWS else 0


def log(msg: str) -> None:
    try:
        with open(LOG_PATH, "a", encoding="utf-8") as f:
            f.write(f"[{time.strftime('%Y-%m-%d %H:%M:%S')}] {msg}\n")
    except Exception:
        pass


def find_llama_server() -> str:
    target_names = {"llama-server.exe"} if IS_WINDOWS else {"llama-server"}
    llama_root = os.path.join(BASE_DIR, "llama")
    if os.path.exists(llama_root):
        for root, _, files in os.walk(llama_root):
            for name in files:
                if name.lower() in target_names:
                    full = os.path.join(root, name)
                    if IS_WINDOWS or os.access(full, os.X_OK):
                        return full
    if not IS_WINDOWS:
        for cand in (
            shutil.which("llama-server"),
            "/opt/homebrew/bin/llama-server",
            "/usr/local/bin/llama-server",
        ):
            if cand and os.path.exists(cand) and os.access(cand, os.X_OK):
                return cand
    return ""


class LlamaManager:
    def __init__(self) -> None:
        self.proc = None
        self.ready = False
        self.starting = False
        self.last_used = time.time()
        self.lock = threading.Lock()

    def is_healthy(self) -> bool:
        try:
            req = urllib.request.Request(f"{LLAMA_URL}/health", method="GET")
            with urllib.request.urlopen(req, timeout=0.4) as resp:
                return resp.status == 200
        except Exception:
            return False

    def ensure_started_async(self) -> bool:
        self.last_used = time.time()
        if CONFIG.get("provider") == "openai_compat":
            return True
        if self.ready and self.proc and self.proc.poll() is None:
            return True
        with self.lock:
            if self.ready and self.proc and self.proc.poll() is None:
                return True
            if not self.starting:
                self.starting = True
                threading.Thread(target=self._start_worker, daemon=True).start()
            return False

    def _start_worker(self) -> None:
        try:
            exe = find_llama_server()
            model_file = next((p for p in MODEL_CANDIDATES if os.path.exists(p)), "")
            if not exe or not model_file:
                log(f"Missing llama-server ({exe}) or GGUF model in {os.path.join(BASE_DIR, 'models')}")
                return
            if self.is_healthy():
                self.ready = True
                return
            cmd = [
                exe,
                "-m", model_file,
                "--host", "127.0.0.1",
                "--port", str(LLAMA_PORT),
                "-ngl", str(CONFIG.get("gpu_layers", 99)),
                "-c", str(CONFIG.get("context_size", 512)),
                "--reasoning-budget", "0",
                "--parallel", "1",
            ]
            dev = str(CONFIG.get("device", "auto")).strip()
            if dev and dev.lower() != "auto":
                cmd.extend(["--device", dev, "--split-mode", "none"])
            env = os.environ.copy()
            if not IS_WINDOWS:
                exe_dir = os.path.dirname(exe)
                ld_key = "DYLD_LIBRARY_PATH" if sys.platform == "darwin" else "LD_LIBRARY_PATH"
                env[ld_key] = exe_dir + (":" + env[ld_key] if env.get(ld_key) else "")
            log("Starting llama-server: " + " ".join(cmd))
            popen_kwargs = dict(
                cwd=os.path.dirname(exe),
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                env=env,
            )
            if IS_WINDOWS:
                popen_kwargs["creationflags"] = CREATE_NO_WINDOW
            self.proc = subprocess.Popen(cmd, **popen_kwargs)
            for _ in range(100):
                if self.proc.poll() is not None:
                    log(f"llama-server exited early with code {self.proc.returncode}")
                    break
                if self.is_healthy():
                    self.ready = True
                    log(f"llama-server ready ({os.path.basename(model_file)}).")
                    return
                time.sleep(0.2)
        except Exception as e:
            log(f"Error starting llama-server: {e}")
        finally:
            self.starting = False

    def stop(self) -> None:
        with self.lock:
            self.ready = False
            if self.proc and self.proc.poll() is None:
                log("Stopping llama-server...")
                try:
                    self.proc.terminate()
                    self.proc.wait(timeout=3)
                except Exception:
                    try:
                        self.proc.kill()
                    except Exception:
                        pass
            self.proc = None

    def idle_watchdog(self) -> None:
        while not os.path.exists(STOP_FLAG):
            time.sleep(15)
            if IDLE_TIMEOUT_SEC > 0 and self.ready and (time.time() - self.last_used > IDLE_TIMEOUT_SEC):
                log("Idle timeout reached; unloading model from GPU/Unified memory.")
                self.stop()


def _candidate_rime_dirs():
    dirs = [os.path.dirname(BASE_DIR)]
    if not IS_WINDOWS:
        home = os.path.expanduser("~")
        dirs.extend([
            os.path.join(home, "Library", "Rime"),
            os.path.join(home, ".local", "share", "fcitx5", "rime"),
            os.path.join(home, ".config", "ibus", "rime"),
            "/Library/Input Methods/Squirrel.app/Contents/SharedSupport",
            "/usr/share/rime-data",
        ])
    return dirs


def _build_pinyin_set():
    initials = ["zh", "ch", "sh", "b", "p", "m", "f", "d", "t", "n", "l", "g", "k", "h", "j", "q", "x", "r", "z", "c", "s", "y", "w", ""]
    finals = [
        "iang", "iong", "uang", "ang", "eng", "ing", "ong", "iao", "ian", "uai", "uan",
        "ai", "ei", "ui", "ao", "ou", "iu", "ie", "ue", "ve", "er", "an", "en", "in", "un", "vn",
        "ia", "ua", "uo", "a", "o", "e", "i", "u", "v",
    ]
    valid = {i + f for i in initials for f in finals if (i + f)}
    for rdir in _candidate_rime_dirs():
        dict_8105 = os.path.join(rdir, "cn_dicts", "8105.dict.yaml")
        if os.path.exists(dict_8105):
            sylls = set()
            try:
                with open(dict_8105, "r", encoding="utf-8") as f:
                    for line in f:
                        if "\t" in line and not line.startswith("#"):
                            parts = line.strip().split("\t")
                            if len(parts) >= 2:
                                for s in parts[1].split():
                                    sylls.add(s.lower())
                                    sylls.add(s.lower().replace("v", "u"))
                if len(sylls) > 300:
                    return sylls
            except Exception:
                pass
    return valid


def _load_english_and_ssh(valid_py: set):
    eng = set()
    for rdir in _candidate_rime_dirs():
        en_dict = os.path.join(rdir, "en_dicts", "en.dict.yaml")
        if os.path.exists(en_dict):
            try:
                with open(en_dict, "r", encoding="utf-8") as f:
                    for line in f:
                        if "\t" in line and not line.startswith("#"):
                            w = line.split("\t", 1)[0].strip().lower()
                            if len(w) >= 5 and w.isalpha() and w not in valid_py:
                                eng.add(w)
                if eng:
                    break
            except Exception:
                pass

    ssh_hosts = set()
    ssh_cfg = os.path.expanduser("~/.ssh/config")
    if os.path.exists(ssh_cfg):
        try:
            with open(ssh_cfg, "r", encoding="utf-8", errors="ignore") as f:
                for line in f:
                    s = line.strip()
                    if s.lower().startswith("host ") and not s.startswith("#"):
                        for alias in s.split()[1:]:
                            if "*" not in alias and "?" not in alias and not alias.startswith("!"):
                                ssh_hosts.add(alias.lower())
        except Exception:
            pass
    return eng, ssh_hosts


VALID_SYLLABLES = _build_pinyin_set()
ENGLISH_WORDS, SSH_HOSTS = _load_english_and_ssh(VALID_SYLLABLES)
EXTRA_USER_TERMS = {str(x).lower() for x in (CONFIG.get("extra_terms") or []) if str(x).strip()}
TECH_WORDS = (
    {
        "python", "git", "rebase", "commit", "merge", "branch", "push", "pull", "stash", "clone",
        "docker", "http", "https", "tcp", "udp", "ssh", "scp", "sftp", "ssl", "api", "rest", "json",
        "yaml", "xml", "html", "css", "sql", "mysql", "redis", "nginx", "linux", "windows", "macos",
        "ubuntu", "debian", "centos", "arch", "port", "host", "server", "local", "remote", "proxy",
        "bug", "debug", "verbose", "trace", "info", "warn", "error", "fix", "code", "cursor",
        "vscode", "zed", "node", "npm", "pnpm", "yarn", "react", "vue", "rust", "golang", "java",
        "conda", "pip", "cuda", "vulkan", "metal", "gpu", "cpu", "llm", "sft", "lora", "qlora",
        "gguf", "vram", "token", "readme", "pr", "curl", "wget", "kill", "grep", "find", "chmod",
        "chown", "sudo",
    }
    | SSH_HOSTS
    | EXTRA_USER_TERMS
) - VALID_SYLLABLES


def _segment_alpha(chunk: str) -> str:
    low = chunk.lower()
    n = len(low)
    dp = [None] * (n + 1)
    dp[n] = (0.0, [])
    for i in range(n - 1, -1, -1):
        best = None
        for length in range(min(16, n - i), 2, -1):
            sub = low[i : i + length]
            if sub in TECH_WORDS and dp[i + length] is not None:
                cost, rest = dp[i + length]
                w_cost = 0.6 if sub in SSH_HOSTS else 0.9
                cand = (cost + w_cost, [chunk[i : i + length]] + rest)
                if best is None or cand[0] < best[0]:
                    best = cand
        for length in range(min(14, n - i), 4, -1):
            sub = low[i : i + length]
            if sub in ENGLISH_WORDS and dp[i + length] is not None:
                cost, rest = dp[i + length]
                cand = (cost + 2.2, [chunk[i : i + length]] + rest)
                if best is None or cand[0] < best[0]:
                    best = cand
        for length in range(min(6, n - i), 0, -1):
            sub = low[i : i + length]
            if sub in VALID_SYLLABLES and dp[i + length] is not None:
                cost, rest = dp[i + length]
                penalty = 1.0 if length >= 2 else (2.8 if sub == "o" else 2.0)
                cand = (cost + penalty, [sub] + rest)
                if best is None or cand[0] < best[0]:
                    best = cand
        if best is None or best[0] > (dp[i + 1][0] + 4.0 if dp[i + 1] else 999.0):
            for length in range(min(6, n - i), 2, -1):
                sub = low[i : i + length]
                for k in range(len(sub) - 1):
                    swapped = sub[:k] + sub[k + 1] + sub[k] + sub[k + 2:]
                    if swapped in VALID_SYLLABLES and dp[i + length] is not None:
                        cost, rest = dp[i + length]
                        cand = (cost + 2.1, [swapped] + rest)
                        if best is None or cand[0] < best[0]:
                            best = cand
        if dp[i + 1] is not None:
            cost, rest = dp[i + 1]
            cand = (cost + 5.0, [chunk[i : i + 1]] + rest)
            if best is None or cand[0] < best[0]:
                best = cand
        dp[i] = best
    return " ".join(dp[0][1]) if dp[0] else chunk


def segment_pinyin(raw: str) -> str:
    tokens = re.findall(r"[A-Za-z]+|[0-9]+|[,;]|[^A-Za-z0-9',;]+", raw)
    out = []
    for tok in tokens:
        if tok == ",":
            out.append("，")
        elif tok == ";":
            out.append("；")
        elif tok.isalpha():
            if tok.isupper() and len(tok) <= 5:
                out.append(tok)
            else:
                out.append(_segment_alpha(tok))
        elif tok.strip():
            out.append(tok.strip())
    return " ".join(out)


def build_messages(mode: str, raw: str, draft: str = "", concepts: dict = None):
    cleaned = segment_pinyin(raw)
    if concepts is None:
        concepts = extract_concepts(mode, raw, cleaned, draft, SSH_HOSTS, VALID_SYLLABLES)
    ctag = concepts.get("summary_tag", "")
    tag_prefix = f"{ctag}\n" if ctag else ""
    both = f"{tag_prefix}拼音与英文分词: {cleaned} | 输入法初稿: {draft}" if draft else f"{tag_prefix}拼音与英文分词: {cleaned}"

    if mode == "@":
        return [
            {
                "role": "system",
                "content": (
                    "你是输入法整段纠错引擎。将『输入法初稿』（可能包含逗号分隔的多个分句）中不通顺的同音错词、简拼误拆或按键误触修正为通顺自然的简体中文整句"
                    "（严格保留句中的中文逗号『，』结构与英文实体原样，不要凭空添加无关内容）。只输出1行修正后的整句。"
                ),
            },
            {"role": "user", "content": "拼音与英文分词: wo zai ben di bu shu le yi ge xiao mo xing | 输入法初稿: 我在本地不会数量而一个小模型"},
            {"role": "assistant", "content": "我在本地部署了一个小模型"},
            {"role": "user", "content": "拼音与英文分词: gan jue zhe ge ke yi kai yuan a ， ying g hui you r xiang yong ba | 输入法初稿: 感觉这个可以开源啊，应该会有人想用个把"},
            {"role": "assistant", "content": "感觉这个可以开源啊，应该会有人想用吧"},
            {"role": "user", "content": "【概念提取: 英文实体=lora】\n拼音与英文分词: ran hou ding qi lora | 输入法初稿: 然后定期 lora"},
            {"role": "assistant", "content": "然后定期 LoRA"},
            {"role": "user", "content": both},
        ]
    elif mode == "fy":
        return [
            {
                "role": "system",
                "content": "你是输入法中译英引擎。结合概念提取中的英文实体与初稿含义，译为2句地道英文（用 ' | ' 分隔），只输出英文。",
            },
            {"role": "user", "content": "【概念提取: 英文实体=bug】\n拼音与英文分词: zhe ge bug yi jing xiu fu le | 输入法初稿: 这个 bug 已经修复了"},
            {"role": "assistant", "content": "This bug has been fixed. | The bug has been resolved."},
            {"role": "user", "content": both},
        ]
    elif mode == "sh":
        intent = f"{tag_prefix}操作意图: {draft}" if draft else f"{tag_prefix}操作意图: {cleaned}"
        net_cmd = (
            "netstat -ano | findstr :3306 || Get-NetTCPConnection -LocalPort 3306"
            if IS_WINDOWS
            else "lsof -i :3306 || ss -tulpn | grep :3306"
        )
        return [
            {
                "role": "system",
                "content": "你是终端命令生成助手。根据【概念提取】与操作意图，只输出1到2条可执行纯命令（多条用 ' || ' 分隔），严禁照抄未提及的端口号，严禁反引号或解释。",
            },
            {"role": "user", "content": "【概念提取: 领域=network | 端口=3306】\n操作意图: 查看占 3306 端口的进程"},
            {"role": "assistant", "content": net_cmd},
            {"role": "user", "content": "【概念提取: 领域=ssh | 英文实体=mybox | 概念参数=VERBOSE_DEBUG(-v)】\n操作意图: 连接 mybox 并且开启 debug 模式"},
            {"role": "assistant", "content": "ssh -v mybox"},
            {"role": "user", "content": intent},
        ]
    else:
        return [
            {
                "role": "system",
                "content": "你是输入法极速AI助手。结合概念提取中的技术实体，直接给出30字以内可直接上屏的精炼简体中文回答，不要寒暄。",
            },
            {"role": "user", "content": both},
        ]


def _call_chat_api(messages: list) -> str:
    if CONFIG.get("provider") == "openai_compat":
        oc = CONFIG.get("openai_compat") or {}
        api_base = str(oc.get("api_base", "")).rstrip("/")
        api_key = str(oc.get("api_key", "")).strip()
        model_name = str(oc.get("model", "deepseek-chat"))
        body = json.dumps({
            "model": model_name,
            "messages": messages,
            "temperature": 0.15,
            "max_tokens": 72,
        }).encode("utf-8")
        req = urllib.request.Request(
            f"{api_base}/chat/completions",
            data=body,
            headers={
                "Content-Type": "application/json",
                "Authorization": f"Bearer {api_key}",
            },
            method="POST",
        )
        with urllib.request.urlopen(req, timeout=6.0) as resp:
            data = json.loads(resp.read().decode("utf-8"))
        return data["choices"][0]["message"]["content"]

    payload = json.dumps({
        "messages": messages,
        "temperature": 0.15,
        "top_p": 0.85,
        "max_tokens": 72,
        "cache_prompt": True,
        "chat_template_kwargs": {"enable_thinking": False},
    }).encode("utf-8")
    conn = http.client.HTTPConnection("127.0.0.1", LLAMA_PORT, timeout=8.0)
    conn.request("POST", "/v1/chat/completions", body=payload, headers={"Content-Type": "application/json"})
    resp = conn.getresponse()
    raw_body = resp.read().decode("utf-8")
    conn.close()
    data = json.loads(raw_body)
    return data["choices"][0]["message"]["content"]


def query_llm(mgr: LlamaManager, mode: str, raw: str, draft: str = "") -> str:
    cleaned = segment_pinyin(raw)
    concepts = extract_concepts(mode, raw, cleaned, draft, SSH_HOSTS, VALID_SYLLABLES)
    rule_cands = concepts.get("rule_candidates") or []

    if not mgr.ensure_started_async():
        for _ in range(15):
            time.sleep(0.15)
            if mgr.ready:
                break
        if not mgr.ready:
            if rule_cands:
                return "\n".join(rule_cands[:3])
            return "⏳ 本地AI模型唤醒中，请1秒后再试"

    try:
        content = _call_chat_api(build_messages(mode, raw, draft, concepts=concepts))
        if "</think>" in content:
            content = content.split("</think>", 1)[1]
        content = content.strip()

        lines = list(rule_cands)
        sep = "||" if mode == "sh" else "|"
        for line in content.splitlines():
            if "=>" in line:
                line = line.split("=>", 1)[1]
            parts = line.split(sep) if mode in ("fy", "sh") else [line]
            for part in parts:
                s = part.strip().strip("`").strip()
                if s and s not in lines:
                    lines.append(s)
        return "\n".join(lines[:3]) if lines else "（AI未生成有效候选）"
    except Exception as e:
        log(f"LLM query error: {e}")
        if CONFIG.get("provider") != "openai_compat":
            mgr.ready = mgr.is_healthy()
        if rule_cands:
            return "\n".join(rule_cands[:3])
        return "⚠️ 本地AI推理超时，请重试"


def _dispatch_request(mgr: LlamaManager, req_text: str) -> str:
    if req_text == "__PING__":
        return "PONG"
    if req_text == "__STOP__":
        with open(STOP_FLAG, "w", encoding="utf-8") as f:
            f.write("1")
        return "STOPPING"
    if "\t" in req_text:
        fields = req_text.split("\t")
        mode = fields[0].strip()
        raw = fields[1].strip() if len(fields) > 1 else ""
        draft = fields[2].strip() if len(fields) > 2 else ""
        t0 = time.perf_counter()
        reply = query_llm(mgr, mode, raw, draft)
        log(f"Req [{mode}] raw={raw!r} draft={draft!r} ({(time.perf_counter()-t0)*1000:.0f}ms) -> {reply!r}")
        return reply
    return query_llm(mgr, "@", req_text)


# ==============================================================================
# Platform IPC Loop 1: Windows Win32 Named Pipes
# ==============================================================================
def _serve_windows(mgr: LlamaManager) -> None:
    import ctypes
    from ctypes import wintypes

    PIPE_REQ = r"\\.\pipe\rime_ai_req"
    PIPE_RESP = r"\\.\pipe\rime_ai_resp"

    kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
    advapi32 = ctypes.WinDLL("advapi32", use_last_error=True)

    class SECURITY_ATTRIBUTES(ctypes.Structure):
        _fields_ = [
            ("nLength", wintypes.DWORD),
            ("lpSecurityDescriptor", ctypes.c_void_p),
            ("bInheritHandle", wintypes.BOOL),
        ]

    class OVERLAPPED(ctypes.Structure):
        _fields_ = [
            ("Internal", ctypes.c_ulonglong),
            ("InternalHigh", ctypes.c_ulonglong),
            ("Offset", wintypes.DWORD),
            ("OffsetHigh", wintypes.DWORD),
            ("hEvent", wintypes.HANDLE),
        ]

    advapi32.ConvertStringSecurityDescriptorToSecurityDescriptorW.restype = wintypes.BOOL
    advapi32.ConvertStringSecurityDescriptorToSecurityDescriptorW.argtypes = [
        wintypes.LPCWSTR, wintypes.DWORD, ctypes.POINTER(ctypes.c_void_p), ctypes.POINTER(wintypes.ULONG),
    ]
    kernel32.CreateNamedPipeW.restype = wintypes.HANDLE
    kernel32.CreateNamedPipeW.argtypes = [
        wintypes.LPCWSTR, wintypes.DWORD, wintypes.DWORD, wintypes.DWORD,
        wintypes.DWORD, wintypes.DWORD, wintypes.DWORD, ctypes.c_void_p,
    ]
    kernel32.CreateEventW.restype = wintypes.HANDLE
    kernel32.CreateEventW.argtypes = [ctypes.c_void_p, wintypes.BOOL, wintypes.BOOL, wintypes.LPCWSTR]
    kernel32.ConnectNamedPipe.restype = wintypes.BOOL
    kernel32.ConnectNamedPipe.argtypes = [wintypes.HANDLE, ctypes.c_void_p]
    kernel32.WaitForSingleObject.restype = wintypes.DWORD
    kernel32.WaitForSingleObject.argtypes = [wintypes.HANDLE, wintypes.DWORD]
    kernel32.GetOverlappedResult.restype = wintypes.BOOL
    kernel32.GetOverlappedResult.argtypes = [
        wintypes.HANDLE, ctypes.c_void_p, ctypes.POINTER(wintypes.DWORD), wintypes.BOOL,
    ]
    kernel32.ReadFile.restype = wintypes.BOOL
    kernel32.ReadFile.argtypes = [
        wintypes.HANDLE, ctypes.c_void_p, wintypes.DWORD, ctypes.POINTER(wintypes.DWORD), ctypes.c_void_p,
    ]
    kernel32.WriteFile.restype = wintypes.BOOL
    kernel32.WriteFile.argtypes = [
        wintypes.HANDLE, ctypes.c_void_p, wintypes.DWORD, ctypes.POINTER(wintypes.DWORD), ctypes.c_void_p,
    ]
    kernel32.FlushFileBuffers.restype = wintypes.BOOL
    kernel32.FlushFileBuffers.argtypes = [wintypes.HANDLE]
    kernel32.DisconnectNamedPipe.restype = wintypes.BOOL
    kernel32.DisconnectNamedPipe.argtypes = [wintypes.HANDLE]
    kernel32.CancelIo.restype = wintypes.BOOL
    kernel32.CancelIo.argtypes = [wintypes.HANDLE]
    kernel32.CloseHandle.restype = wintypes.BOOL
    kernel32.CloseHandle.argtypes = [wintypes.HANDLE]
    kernel32.CreateMutexW.restype = wintypes.HANDLE
    kernel32.CreateMutexW.argtypes = [ctypes.c_void_p, wintypes.BOOL, wintypes.LPCWSTR]

    mutex = kernel32.CreateMutexW(None, False, "Local\\RimeAiBridgeSingletonMutex")
    if ctypes.get_last_error() == 183:
        log("Bridge already running; exiting duplicate.")
        return

    sd = ctypes.c_void_p()
    sa = None
    if advapi32.ConvertStringSecurityDescriptorToSecurityDescriptorW(
        "D:(A;;GA;;;WD)(A;;GA;;;AC)S:(ML;;NW;;;LW)", 1, ctypes.byref(sd), None
    ):
        sa = SECURITY_ATTRIBUTES(ctypes.sizeof(SECURITY_ATTRIBUTES), sd.value, False)

    INVALID_HANDLE_VALUE = ctypes.c_void_p(-1).value

    def create_pair():
        sa_ptr = ctypes.byref(sa) if sa is not None else None
        hr = kernel32.CreateNamedPipeW(PIPE_REQ, 0x00000001 | 0x40000000, 0, 4, 4096, 4096, 0, sa_ptr)
        hs = kernel32.CreateNamedPipeW(PIPE_RESP, 0x00000002 | 0x40000000, 0, 4, 8192, 8192, 0, sa_ptr)
        return hr, hs

    def connect_timeout(hp, ms):
        ev = kernel32.CreateEventW(None, True, False, None)
        if not ev:
            return False
        try:
            ov = OVERLAPPED(hEvent=ev)
            if kernel32.ConnectNamedPipe(hp, ctypes.byref(ov)):
                return True
            err = ctypes.get_last_error()
            if err == 535:
                return True
            if err == 997:
                if kernel32.WaitForSingleObject(ev, ms) == 0:
                    return True
                kernel32.CancelIo(hp)
            return False
        finally:
            kernel32.CloseHandle(ev)

    def read_all(hp):
        chunks = []
        buf = ctypes.create_string_buffer(4096)
        ev = kernel32.CreateEventW(None, True, False, None)
        try:
            while True:
                ov = OVERLAPPED(hEvent=ev)
                rd = wintypes.DWORD(0)
                if not kernel32.ReadFile(hp, buf, 4096, ctypes.byref(rd), ctypes.byref(ov)):
                    if ctypes.get_last_error() == 997:
                        if kernel32.WaitForSingleObject(ev, 2000) != 0:
                            kernel32.CancelIo(hp)
                            break
                        if not kernel32.GetOverlappedResult(hp, ctypes.byref(ov), ctypes.byref(rd), False):
                            break
                    else:
                        break
                if rd.value == 0:
                    break
                chunks.append(buf.raw[: rd.value])
            return b"".join(chunks)
        finally:
            kernel32.CloseHandle(ev)

    def write_all(hp, data):
        ev = kernel32.CreateEventW(None, True, False, None)
        try:
            ov = OVERLAPPED(hEvent=ev)
            wr = wintypes.DWORD(0)
            if not kernel32.WriteFile(hp, data, len(data), ctypes.byref(wr), ctypes.byref(ov)):
                if ctypes.get_last_error() == 997:
                    if kernel32.WaitForSingleObject(ev, 2000) != 0:
                        kernel32.CancelIo(hp)
                        return
                    kernel32.GetOverlappedResult(hp, ctypes.byref(ov), ctypes.byref(wr), False)
            kernel32.FlushFileBuffers(hp)
        finally:
            kernel32.CloseHandle(ev)

    h_req, h_resp = create_pair()
    try:
        while not os.path.exists(STOP_FLAG):
            if h_req == INVALID_HANDLE_VALUE or h_resp == INVALID_HANDLE_VALUE:
                time.sleep(0.1)
                h_req, h_resp = create_pair()
                continue
            if not connect_timeout(h_req, 1000):
                continue
            raw_bytes = read_all(h_req)
            kernel32.DisconnectNamedPipe(h_req)
            kernel32.CloseHandle(h_req)

            reply = _dispatch_request(mgr, raw_bytes.decode("utf-8", errors="replace").strip())
            next_req, next_resp = create_pair()

            if connect_timeout(h_resp, 2000):
                write_all(h_resp, (reply.rstrip("\r\n") + "\n__END__\n").encode("utf-8"))
                time.sleep(0.015)
                kernel32.DisconnectNamedPipe(h_resp)
            kernel32.CloseHandle(h_resp)
            h_req, h_resp = next_req, next_resp
    finally:
        if h_req != INVALID_HANDLE_VALUE:
            kernel32.CloseHandle(h_req)
        if h_resp != INVALID_HANDLE_VALUE:
            kernel32.CloseHandle(h_resp)
        if mutex:
            kernel32.CloseHandle(mutex)


# ==============================================================================
# Platform IPC Loop 2: macOS / Linux POSIX FIFOs (mkfifo + 3s Heartbeat Guard)
# ==============================================================================
def _serve_posix(mgr: LlamaManager) -> None:
    import fcntl
    import select
    import stat

    raw_user = os.environ.get("USER") or os.environ.get("LOGNAME") or "default"
    safe_user = re.sub(r"[^A-Za-z0-9_-]", "_", raw_user)
    fifo_req = f"/tmp/rime_ai_req_{safe_user}"
    fifo_resp = f"/tmp/rime_ai_resp_{safe_user}"
    ready_file = f"/tmp/rime_ai_ready_{safe_user}"
    lock_file = f"/tmp/rime_ai_lock_{safe_user}"

    lock_fd = open(lock_file, "w")
    try:
        fcntl.flock(lock_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        log("POSIX bridge already running; exiting duplicate.")
        return

    def ensure_fifo(path: str) -> None:
        if os.path.exists(path):
            try:
                if not stat.S_ISFIFO(os.stat(path).st_mode):
                    os.unlink(path)
            except OSError:
                pass
        if not os.path.exists(path):
            os.mkfifo(path, 0o600)
            os.chmod(path, 0o600)

    def write_heartbeat() -> None:
        tmp = ready_file + ".tmp"
        try:
            with open(tmp, "w", encoding="utf-8") as f:
                f.write(f"{int(time.time())}\n")
            os.replace(tmp, ready_file)
        except OSError:
            pass

    def cleanup_ipc(*_args) -> None:
        for p in (ready_file, fifo_req, fifo_resp):
            try:
                if os.path.exists(p):
                    os.unlink(p)
            except OSError:
                pass

    atexit.register(cleanup_ipc)
    for sig in (signal.SIGTERM, signal.SIGINT):
        signal.signal(sig, lambda _s, _f: (open(STOP_FLAG, "w").write("1"), cleanup_ipc()))

    ensure_fifo(fifo_req)
    ensure_fifo(fifo_resp)
    write_heartbeat()

    def heartbeat_loop() -> None:
        while not os.path.exists(STOP_FLAG):
            write_heartbeat()
            time.sleep(3)

    threading.Thread(target=heartbeat_loop, daemon=True).start()

    # Open dummy O_RDWR descriptor on fifo_req so select() waits cleanly without EOF spin
    # while ensuring Lua's io.open(fifo_req, "wb") NEVER blocks waiting for a reader!
    while not os.path.exists(STOP_FLAG):
        ensure_fifo(fifo_req)
        ensure_fifo(fifo_resp)
        rd_fd = os.open(fifo_req, os.O_RDONLY | os.O_NONBLOCK)
        keep_fd = os.open(fifo_req, os.O_WRONLY | os.O_NONBLOCK)
        try:
            buf = b""
            while not os.path.exists(STOP_FLAG):
                rlist, _, _ = select.select([rd_fd], [], [], 1.0)
                if not rlist:
                    continue
                try:
                    chunk = os.read(rd_fd, 4096)
                except OSError as e:
                    if e.errno in (errno.EAGAIN, errno.EWOULDBLOCK):
                        continue
                    break
                if not chunk:
                    continue
                buf += chunk
                while b"\n" in buf:
                    line_bytes, buf = buf.split(b"\n", 1)
                    req_text = line_bytes.decode("utf-8", errors="replace").strip()
                    if not req_text:
                        continue
                    reply = _dispatch_request(mgr, req_text)
                    payload = (reply.rstrip("\r\n") + "\n__END__\n").encode("utf-8")
                    # Wait up to 2.5s for Lua reader to open fifo_resp
                    deadline = time.time() + 2.5
                    wr_fd = -1
                    while time.time() < deadline:
                        try:
                            wr_fd = os.open(fifo_resp, os.O_WRONLY | os.O_NONBLOCK)
                            break
                        except OSError as e:
                            if e.errno == errno.ENXIO:
                                time.sleep(0.005)
                                continue
                            break
                    if wr_fd >= 0:
                        try:
                            os.write(wr_fd, payload)
                        finally:
                            os.close(wr_fd)
        finally:
            os.close(keep_fd)
            os.close(rd_fd)
    cleanup_ipc()


def serve() -> None:
    if os.path.exists(STOP_FLAG):
        try:
            os.remove(STOP_FLAG)
        except Exception:
            pass

    mgr = LlamaManager()
    if "--lazy" not in sys.argv:
        mgr.ensure_started_async()
    threading.Thread(target=mgr.idle_watchdog, daemon=True).start()
    log(f"Rime AI Bridge started (platform={sys.platform}, lazy={'--lazy' in sys.argv}, provider={CONFIG.get('provider')}).")

    try:
        if IS_WINDOWS:
            _serve_windows(mgr)
        else:
            _serve_posix(mgr)
    finally:
        mgr.stop()
        log("Rime AI Bridge stopped.")


if __name__ == "__main__":
    serve()
