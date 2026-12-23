# -*- coding: utf-8 -*-
"""
Lightweight NLP Concept, Entity & Slot Extraction Layer (< 0.5 ms, 0 MB VRAM).
1. Environment Entity Anchoring: SSH hosts (~/.ssh/config), ports, paths, CLI tools, tech terms.
2. Semantic Concept & Flag Mapping: maps natural-language modifier phrases (e.g. 开启debug模式,
   指定端口, 实时日志, 强制, 后台, 递归) to canonical domain concepts & CLI flag hints.
3. Personal Concept Memory Retrieval (BM25/n-gram): immediately recalls past user corrections
   from sft_dataset/raw_events.jsonl before the next periodic LoRA SFT run even happens.
"""
import json
import os
import re
from typing import Dict, List, Tuple

AI_DIR = os.path.dirname(os.path.abspath(__file__))
RAW_EVENTS_PATH = os.path.join(AI_DIR, "sft_dataset", "raw_events.jsonl")

TOOL_CONCEPTS: List[Tuple[str, List[str]]] = [
    ("ssh",        ["ssh", "远程连接", "登录服务器", "连服务器"]),
    ("scp",        ["scp", "上传文件", "下载文件", "传到服务器", "从服务器拷"]),
    ("git",        ["git", "提交", "分支", "变基", "合并分支", "暂存", "回滚", "撤销提交", "commit", "rebase", "branch", "stash"]),
    ("docker",     ["docker", "容器", "镜像", "compose"]),
    ("network",    ["端口", "占用", "进程", "监听", "port", "netstat", "ping", "curl"]),
    ("file_ops",   ["目录", "文件夹", "查找文件", "权限", "压缩", "解压", "日志"]),
    ("python",     ["python", "虚拟环境", "pip", "pytest", "conda"]),
]

MODIFIER_RULES: List[Tuple[str, str, Dict[str, str]]] = [
    (
        "VERBOSE_DEBUG",
        r"(debug|verbose|调试模式|调试日志|详细输出|详细日志|排错模式|kai\s*qi\s*debug)",
        {
            "ssh": "-v（详细调试可用 -vvv）",
            "scp": "-v",
            "curl": "-v",
            "pytest": "-vv -s",
            "git": "GIT_TRACE=1",
            "default": "--verbose / --debug / -v",
        },
    ),
    (
        "CUSTOM_PORT",
        r"(端口|duan\s*kou|port)\s*(\d{2,5})|(\d{2,5})\s*(端口|duan\s*kou)",
        {
            "ssh": "-p {port}",
            "scp": "-P {port}",
            "network": "端口过滤 :{port} / -LocalPort {port}",
            "default": "--port {port}",
        },
    ),
    (
        "PORT_FORWARD_TUNNEL",
        r"(端口转发|隧道|本地转发|映射到本地|tunnel|forward)",
        {
            "ssh": "-L <本地端口>:127.0.0.1:<远程端口> -N",
            "default": "port-forward",
        },
    ),
    (
        "BACKGROUND_DAEMON",
        r"(后台运行|静默运行|不执行命令|守护进程|background|daemon)",
        {
            "ssh": "-fN",
            "docker": "-d",
            "default": "后台运行",
        },
    ),
    (
        "FOLLOW_REALTIME",
        r"(实时查看|持续跟踪|滚动查看|tail|follow|shi\s*shi)",
        {
            "docker": "logs -f --tail 100",
            "file_ops": "Get-Content -Wait -Tail 50（Linux: tail -f）",
            "default": "-f",
        },
    ),
    (
        "SHOW_ALL",
        r"(所有|全部|包含已停止|包含隐藏|suo\s*you|quan\s*bu)",
        {
            "docker": "-a",
            "git": "-a",
            "file_ops": "-Force（Linux: -la）",
            "default": "-a / --all",
        },
    ),
    (
        "FORCE_NO_PROMPT",
        r"(强制|不确认|强杀|force|qiang\s*zhi)",
        {
            "git": "--force-with-lease / -f",
            "docker": "-f",
            "network": "taskkill /F /PID <pid>",
            "default": "-f / --force",
        },
    ),
    (
        "RECURSIVE",
        r"(递归|整个目录|整个文件夹|包含子目录|recursive)",
        {
            "scp": "-r",
            "file_ops": "-Recurse（Linux: -r）",
            "default": "-r",
        },
    ),
]


def _char_bigrams(s: str) -> set:
    s = re.sub(r"\s+", "", s.lower())
    if len(s) < 2:
        return {s} if s else set()
    return {s[i : i + 2] for i in range(len(s) - 1)}


class PersonalConceptMemory:
    """Hot-reloads user's personal SFT history to retrieve relevant concept/habit pairs in <0.3ms."""

    def __init__(self) -> None:
        self._mtime = 0.0
        self._entries: List[dict] = []

    def _reload_if_needed(self) -> None:
        if not os.path.exists(RAW_EVENTS_PATH):
            return
        try:
            mtime = os.path.getmtime(RAW_EVENTS_PATH)
            if mtime == self._mtime:
                return
            self._mtime = mtime
            dedup = {}
            with open(RAW_EVENTS_PATH, "r", encoding="utf-8", errors="ignore") as f:
                for line in f:
                    line = line.strip()
                    if not line:
                        continue
                    try:
                        rec = json.loads(line)
                    except Exception:
                        continue
                    if rec.get("event") == "fluency_anchor":
                        continue
                    key = (rec.get("mode", "@"), (rec.get("raw") or "").lower())
                    rec["_bg"] = _char_bigrams((rec.get("draft") or "") + (rec.get("raw") or ""))
                    dedup[key] = rec
            self._entries = list(dedup.values())[-500:]
        except Exception:
            pass

    def retrieve(self, mode: str, query_text: str, top_k: int = 2) -> List[Tuple[str, str]]:
        self._reload_if_needed()
        if not self._entries:
            return []
        q_bg = _char_bigrams(query_text)
        if not q_bg:
            return []
        scored = []
        for rec in self._entries:
            if rec.get("mode") != mode:
                continue
            ebg = rec.get("_bg") or set()
            if not ebg:
                continue
            overlap = len(q_bg & ebg) / max(1, len(q_bg | ebg))
            if overlap >= 0.28:
                src = rec.get("draft") or rec.get("raw") or ""
                tgt = rec.get("target") or ""
                if src and tgt:
                    scored.append((overlap, src, tgt))
        scored.sort(key=lambda x: x[0], reverse=True)
        return [(s, t) for _, s, t in scored[:top_k]]


MEMORY = PersonalConceptMemory()


def extract_concepts(mode: str, raw: str, segmented: str, draft: str, ssh_hosts: set, valid_syllables: set = None) -> dict:
    combined = f"{draft} {segmented}".strip()
    tokens = segmented.split()

    py_set = valid_syllables or set()
    hosts = []
    tech_entities = []
    for t in tokens:
        low = t.lower()
        if low in ssh_hosts and t not in hosts:
            hosts.append(t)
        elif re.match(r"^[A-Za-z][A-Za-z0-9_.-]{1,}$", t) and len(low) >= 2:
            if low not in py_set and t not in tech_entities:
                tech_entities.append(t)

    ports = re.findall(r"\b(\d{2,5})\b", combined)
    primary_port = ports[0] if ports else ""

    domain = "general"
    if hosts and any(k in combined.lower() for k in ("上传", "下载", "scp", "传到", "拷贝")):
        domain = "scp"
    elif hosts or any(w in combined.lower() for w in ("ssh", "远程连接", "登录")):
        domain = "ssh"
    else:
        for dom, cues in TOOL_CONCEPTS:
            if any(c in combined.lower() for c in cues):
                domain = dom
                break

    modifiers = []
    concept_ids = set()
    for cid, pattern, hint_map in MODIFIER_RULES:
        m = re.search(pattern, combined, flags=re.IGNORECASE)
        if m:
            concept_ids.add(cid)
            hint_tpl = hint_map.get(domain, hint_map.get("default", ""))
            hint_val = hint_tpl.format(port=primary_port or "<端口>")
            modifiers.append({"concept": cid, "hint": hint_val})

    rule_cands = []
    if mode == "sh":
        target_host = hosts[0] if hosts else ""
        if not target_host and domain == "ssh":
            for t in tech_entities:
                if t.lower() not in ("ssh", "debug", "verbose", "port", "mode", "sudo"):
                    target_host = t
                    break
        if domain == "ssh" and target_host:
            flags = []
            if "VERBOSE_DEBUG" in concept_ids:
                flags.append("-v")
            if "CUSTOM_PORT" in concept_ids and primary_port:
                flags.append(f"-p {primary_port}")
            if "BACKGROUND_DAEMON" in concept_ids:
                flags.append("-fN")
            flag_str = (" ".join(flags) + " ") if flags else ""
            rule_cands.append(f"ssh {flag_str}{target_host}")
            if "VERBOSE_DEBUG" in concept_ids:
                flags_vvv = ["-vvv" if f == "-v" else f for f in flags]
                rule_cands.append(f"ssh {' '.join(flags_vvv)} {target_host}")

    personal_hits = MEMORY.retrieve(mode, combined, top_k=2)

    parts = []
    if domain != "general":
        parts.append(f"领域={domain}")
    if hosts:
        parts.append(f"SSH主机={','.join(hosts)}")
    if primary_port:
        parts.append(f"端口={primary_port}")
    if tech_entities:
        parts.append(f"英文实体={','.join(tech_entities[:5])}")
    if modifiers:
        mod_str = "; ".join(f"{m['concept']}({m['hint']})" for m in modifiers)
        parts.append(f"概念参数={mod_str}")
    if rule_cands:
        parts.append(f"语法槽位合成={rule_cands[0]}")
    if personal_hits:
        hab = "; ".join(f"{s}->{t}" for s, t in personal_hits)
        parts.append(f"个人历史偏好={hab}")

    summary_tag = "【概念提取: " + " | ".join(parts) + "】" if parts else ""
    return {
        "domain": domain,
        "hosts": hosts,
        "port": primary_port,
        "tech_entities": tech_entities,
        "modifiers": modifiers,
        "rule_candidates": rule_cands,
        "personal_hits": personal_hits,
        "summary_tag": summary_tag,
    }
