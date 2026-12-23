#include "stdafx.h"

#ifdef min
#undef min
#endif
#ifdef max
#undef max
#endif

#include "WeaselAiEngine.h"

#include <WeaselUtility.h>
#include <sddl.h>
#include <shellapi.h>
#include <winhttp.h>

#include <algorithm>
#include <cctype>
#include <chrono>
#include <cstdio>
#include <ctime>
#include <fstream>
#include <sstream>

#pragma comment(lib, "winhttp.lib")
#pragma comment(lib, "advapi32.lib")

namespace fs = std::filesystem;

namespace {

constexpr const wchar_t* kPipeReqName = L"\\\\.\\pipe\\rime_ai_req";
constexpr const wchar_t* kPipeRespName = L"\\\\.\\pipe\\rime_ai_resp";
constexpr const wchar_t* kBridgeMutexName =
    L"Local\\RimeAiBridgeSingletonMutex";

long long NowEpochSec() {
  using namespace std::chrono;
  return duration_cast<seconds>(system_clock::now().time_since_epoch()).count();
}

std::string ToLowerAscii(std::string s) {
  for (char& c : s) {
    if (c >= 'A' && c <= 'Z') {
      c = static_cast<char>(c - 'A' + 'a');
    }
  }
  return s;
}

std::string TrimAscii(const std::string& s) {
  size_t b = 0;
  while (b < s.size() && static_cast<unsigned char>(s[b]) <= 0x20) {
    ++b;
  }
  size_t e = s.size();
  while (e > b && static_cast<unsigned char>(s[e - 1]) <= 0x20) {
    --e;
  }
  return s.substr(b, e - b);
}

bool IsAllAlphaAscii(const std::string& s) {
  if (s.empty())
    return false;
  for (char c : s) {
    if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')))
      return false;
  }
  return true;
}

bool IsAllUpperAscii(const std::string& s) {
  if (s.empty())
    return false;
  for (char c : s) {
    if (!(c >= 'A' && c <= 'Z'))
      return false;
  }
  return true;
}

std::vector<std::string> SplitWhitespace(const std::string& s) {
  std::vector<std::string> out;
  size_t i = 0;
  while (i < s.size()) {
    while (i < s.size() && static_cast<unsigned char>(s[i]) <= 0x20)
      ++i;
    size_t j = i;
    while (j < s.size() && static_cast<unsigned char>(s[j]) > 0x20)
      ++j;
    if (j > i)
      out.push_back(s.substr(i, j - i));
    i = j;
  }
  return out;
}

std::vector<std::string> SplitByDelimiter(const std::string& s,
                                          const std::string& delim) {
  std::vector<std::string> out;
  if (delim.empty()) {
    out.push_back(s);
    return out;
  }
  size_t start = 0;
  while (start <= s.size()) {
    size_t pos = s.find(delim, start);
    if (pos == std::string::npos) {
      out.push_back(s.substr(start));
      break;
    }
    out.push_back(s.substr(start, pos - start));
    start = pos + delim.size();
  }
  return out;
}

std::string JsonEscape(const std::string& s) {
  std::string out;
  out.reserve(s.size() + 16);
  for (unsigned char c : s) {
    switch (c) {
      case '\"':
        out += "\\\"";
        break;
      case '\\':
        out += "\\\\";
        break;
      case '\b':
        out += "\\b";
        break;
      case '\f':
        out += "\\f";
        break;
      case '\n':
        out += "\\n";
        break;
      case '\r':
        out += "\\r";
        break;
      case '\t':
        out += "\\t";
        break;
      default:
        if (c < 0x20) {
          char buf[8];
          std::snprintf(buf, sizeof(buf), "\\u%04x", c);
          out += buf;
        } else {
          out.push_back(static_cast<char>(c));
        }
        break;
    }
  }
  return out;
}

void AppendUtf8Codepoint(uint32_t cp, std::string* out) {
  if (cp <= 0x7F) {
    out->push_back(static_cast<char>(cp));
  } else if (cp <= 0x7FF) {
    out->push_back(static_cast<char>(0xC0 | ((cp >> 6) & 0x1F)));
    out->push_back(static_cast<char>(0x80 | (cp & 0x3F)));
  } else if (cp <= 0xFFFF) {
    out->push_back(static_cast<char>(0xE0 | ((cp >> 12) & 0x0F)));
    out->push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
    out->push_back(static_cast<char>(0x80 | (cp & 0x3F)));
  } else if (cp <= 0x10FFFF) {
    out->push_back(static_cast<char>(0xF0 | ((cp >> 18) & 0x07)));
    out->push_back(static_cast<char>(0x80 | ((cp >> 12) & 0x3F)));
    out->push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
    out->push_back(static_cast<char>(0x80 | (cp & 0x3F)));
  }
}

bool ParseHex4(const std::string& s, size_t pos, uint32_t* out) {
  if (pos + 4 > s.size())
    return false;
  uint32_t val = 0;
  for (size_t i = 0; i < 4; ++i) {
    char c = s[pos + i];
    val <<= 4;
    if (c >= '0' && c <= '9')
      val |= static_cast<uint32_t>(c - '0');
    else if (c >= 'a' && c <= 'f')
      val |= static_cast<uint32_t>(10 + c - 'a');
    else if (c >= 'A' && c <= 'F')
      val |= static_cast<uint32_t>(10 + c - 'A');
    else
      return false;
  }
  *out = val;
  return true;
}

bool ParseJsonStringAt(const std::string& json,
                       size_t quote_pos,
                       std::string* out,
                       size_t* end_pos) {
  if (quote_pos >= json.size() || json[quote_pos] != '\"')
    return false;
  std::string res;
  size_t i = quote_pos + 1;
  while (i < json.size()) {
    char c = json[i++];
    if (c == '\"') {
      *out = std::move(res);
      if (end_pos)
        *end_pos = i;
      return true;
    }
    if (c == '\\') {
      if (i >= json.size())
        return false;
      char esc = json[i++];
      switch (esc) {
        case '\"':
          res.push_back('\"');
          break;
        case '\\':
          res.push_back('\\');
          break;
        case '/':
          res.push_back('/');
          break;
        case 'b':
          res.push_back('\b');
          break;
        case 'f':
          res.push_back('\f');
          break;
        case 'n':
          res.push_back('\n');
          break;
        case 'r':
          res.push_back('\r');
          break;
        case 't':
          res.push_back('\t');
          break;
        case 'u': {
          uint32_t cp = 0;
          if (!ParseHex4(json, i, &cp))
            return false;
          i += 4;
          if (cp >= 0xD800 && cp <= 0xDBFF && i + 6 <= json.size() &&
              json[i] == '\\' && json[i + 1] == 'u') {
            uint32_t low = 0;
            if (ParseHex4(json, i + 2, &low) && low >= 0xDC00 &&
                low <= 0xDFFF) {
              cp = 0x10000 + (((cp - 0xD800) << 10) | (low - 0xDC00));
              i += 6;
            }
          }
          AppendUtf8Codepoint(cp, &res);
          break;
        }
        default:
          res.push_back(esc);
          break;
      }
    } else {
      res.push_back(c);
    }
  }
  return false;
}

size_t FindJsonKeyValuePos(const std::string& json,
                           const std::string& key,
                           size_t from_pos = 0) {
  std::string needle = "\"" + key + "\"";
  size_t pos = from_pos;
  while ((pos = json.find(needle, pos)) != std::string::npos) {
    size_t p = pos + needle.size();
    while (p < json.size() && static_cast<unsigned char>(json[p]) <= 0x20)
      ++p;
    if (p < json.size() && json[p] == ':') {
      ++p;
      while (p < json.size() && static_cast<unsigned char>(json[p]) <= 0x20)
        ++p;
      return p;
    }
    pos += needle.size();
  }
  return std::string::npos;
}

bool JsonGetString(const std::string& json,
                   const std::string& key,
                   std::string* out,
                   size_t from_pos = 0) {
  size_t p = FindJsonKeyValuePos(json, key, from_pos);
  if (p == std::string::npos || p >= json.size() || json[p] != '\"')
    return false;
  return ParseJsonStringAt(json, p, out, nullptr);
}

bool JsonGetInt(const std::string& json, const std::string& key, int* out) {
  size_t p = FindJsonKeyValuePos(json, key);
  if (p == std::string::npos || p >= json.size())
    return false;
  size_t e = p;
  if (json[e] == '-')
    ++e;
  while (e < json.size() && std::isdigit(static_cast<unsigned char>(json[e])))
    ++e;
  if (e == p || (e == p + 1 && json[p] == '-'))
    return false;
  try {
    *out = std::stoi(json.substr(p, e - p));
    return true;
  } catch (...) {
    return false;
  }
}

bool JsonGetBool(const std::string& json, const std::string& key, bool* out) {
  size_t p = FindJsonKeyValuePos(json, key);
  if (p == std::string::npos)
    return false;
  if (json.compare(p, 4, "true") == 0) {
    *out = true;
    return true;
  }
  if (json.compare(p, 5, "false") == 0) {
    *out = false;
    return true;
  }
  return false;
}

std::vector<std::string> JsonGetStringArray(const std::string& json,
                                            const std::string& key) {
  std::vector<std::string> res;
  size_t p = FindJsonKeyValuePos(json, key);
  if (p == std::string::npos || p >= json.size() || json[p] != '[')
    return res;
  ++p;
  while (p < json.size()) {
    while (p < json.size() &&
           (static_cast<unsigned char>(json[p]) <= 0x20 || json[p] == ','))
      ++p;
    if (p >= json.size() || json[p] == ']')
      break;
    if (json[p] == '\"') {
      std::string item;
      size_t next_p = p;
      if (!ParseJsonStringAt(json, p, &item, &next_p))
        break;
      if (!item.empty())
        res.push_back(item);
      p = next_p;
    } else {
      break;
    }
  }
  return res;
}

std::vector<std::string> SplitUtf8Chars(const std::string& s) {
  std::vector<std::string> chars;
  size_t i = 0;
  while (i < s.size()) {
    unsigned char c = static_cast<unsigned char>(s[i]);
    if (c <= 0x20) {
      ++i;
      continue;
    }
    size_t len = 1;
    if ((c & 0xE0) == 0xC0)
      len = 2;
    else if ((c & 0xF0) == 0xE0)
      len = 3;
    else if ((c & 0xF8) == 0xF0)
      len = 4;
    if (i + len > s.size())
      len = 1;
    std::string ch = s.substr(i, len);
    if (len == 1 && ch[0] >= 'A' && ch[0] <= 'Z')
      ch[0] = static_cast<char>(ch[0] - 'A' + 'a');
    chars.push_back(std::move(ch));
    i += len;
  }
  return chars;
}

std::unordered_set<std::string> MakeUtf8Bigrams(const std::string& s) {
  std::unordered_set<std::string> out;
  auto chars = SplitUtf8Chars(s);
  if (chars.empty())
    return out;
  if (chars.size() == 1) {
    out.insert(chars[0]);
    return out;
  }
  for (size_t i = 0; i + 1 < chars.size(); ++i) {
    out.insert(chars[i] + chars[i + 1]);
  }
  return out;
}

bool ContainsAny(const std::string& text_low,
                 const std::vector<std::string>& needles) {
  for (const auto& n : needles) {
    if (text_low.find(n) != std::string::npos)
      return true;
  }
  return false;
}

std::string FindFirstPortNumber(const std::string& s) {
  size_t i = 0;
  while (i < s.size()) {
    if (std::isdigit(static_cast<unsigned char>(s[i]))) {
      size_t j = i;
      while (j < s.size() && std::isdigit(static_cast<unsigned char>(s[j])))
        ++j;
      size_t len = j - i;
      if (len >= 2 && len <= 5) {
        int val = std::stoi(s.substr(i, len));
        if (val >= 20 && val <= 65535 && !(val >= 2020 && val <= 2035)) {
          return s.substr(i, len);
        }
      }
      i = j;
    } else {
      ++i;
    }
  }
  return "";
}

HANDLE CreatePermissivePipe(const wchar_t* name,
                            DWORD open_mode,
                            DWORD buf_size) {
  PSECURITY_DESCRIPTOR sd = NULL;
  SECURITY_ATTRIBUTES sa{};
  SECURITY_ATTRIBUTES* sa_ptr = NULL;
  if (ConvertStringSecurityDescriptorToSecurityDescriptorW(
          L"D:(A;;GA;;;WD)(A;;GA;;;AC)S:(ML;;NW;;;LW)", SDDL_REVISION_1, &sd,
          NULL)) {
    sa.nLength = sizeof(SECURITY_ATTRIBUTES);
    sa.lpSecurityDescriptor = sd;
    sa.bInheritHandle = FALSE;
    sa_ptr = &sa;
  }
  HANDLE h = CreateNamedPipeW(name, open_mode | FILE_FLAG_OVERLAPPED,
                              PIPE_TYPE_BYTE | PIPE_WAIT, 4, buf_size, buf_size,
                              0, sa_ptr);
  if (sd) {
    LocalFree(sd);
  }
  return h;
}

bool ConnectPipeInterruptible(HANDLE h_pipe,
                              HANDLE stop_event,
                              DWORD timeout_ms) {
  HANDLE ev = CreateEventW(NULL, TRUE, FALSE, NULL);
  if (!ev)
    return false;
  OVERLAPPED ov{};
  ov.hEvent = ev;
  BOOL ok = ConnectNamedPipe(h_pipe, &ov);
  if (ok) {
    CloseHandle(ev);
    return true;
  }
  DWORD err = GetLastError();
  if (err == ERROR_PIPE_CONNECTED) {
    CloseHandle(ev);
    return true;
  }
  bool connected = false;
  if (err == ERROR_IO_PENDING) {
    HANDLE waits[2] = {ev, stop_event};
    DWORD count = stop_event ? 2 : 1;
    DWORD w = WaitForMultipleObjects(count, waits, FALSE, timeout_ms);
    if (w == WAIT_OBJECT_0) {
      connected = true;
    } else {
      CancelIo(h_pipe);
    }
  }
  CloseHandle(ev);
  return connected;
}

std::string PipeReadAll(HANDLE h_pipe, HANDLE stop_event) {
  std::string out;
  char buf[4096];
  HANDLE ev = CreateEventW(NULL, TRUE, FALSE, NULL);
  if (!ev)
    return out;
  while (true) {
    ResetEvent(ev);
    OVERLAPPED ov{};
    ov.hEvent = ev;
    DWORD read_bytes = 0;
    BOOL ok = ReadFile(h_pipe, buf, sizeof(buf), &read_bytes, &ov);
    if (!ok) {
      DWORD err = GetLastError();
      if (err == ERROR_IO_PENDING) {
        HANDLE waits[2] = {ev, stop_event};
        DWORD count = stop_event ? 2 : 1;
        if (WaitForMultipleObjects(count, waits, FALSE, 2000) !=
            WAIT_OBJECT_0) {
          CancelIo(h_pipe);
          break;
        }
        if (!GetOverlappedResult(h_pipe, &ov, &read_bytes, FALSE))
          break;
      } else {
        break;
      }
    }
    if (read_bytes == 0)
      break;
    out.append(buf, read_bytes);
  }
  CloseHandle(ev);
  return out;
}

bool PipeWriteAll(HANDLE h_pipe, const std::string& data, HANDLE stop_event) {
  HANDLE ev = CreateEventW(NULL, TRUE, FALSE, NULL);
  if (!ev)
    return false;
  OVERLAPPED ov{};
  ov.hEvent = ev;
  DWORD written = 0;
  BOOL ok = WriteFile(h_pipe, data.data(), static_cast<DWORD>(data.size()),
                      &written, &ov);
  if (!ok) {
    DWORD err = GetLastError();
    if (err == ERROR_IO_PENDING) {
      HANDLE waits[2] = {ev, stop_event};
      DWORD count = stop_event ? 2 : 1;
      if (WaitForMultipleObjects(count, waits, FALSE, 2000) != WAIT_OBJECT_0) {
        CancelIo(h_pipe);
        CloseHandle(ev);
        return false;
      }
      if (!GetOverlappedResult(h_pipe, &ov, &written, FALSE)) {
        CloseHandle(ev);
        return false;
      }
    } else {
      CloseHandle(ev);
      return false;
    }
  }
  FlushFileBuffers(h_pipe);
  CloseHandle(ev);
  return true;
}

const char* kDefaultConfigJson =
    "{\n"
    "  \"enabled\": true,\n"
    "  \"provider\": \"local\",\n"
    "  \"port\": 18964,\n"
    "  \"idle_timeout_sec\": 180,\n"
    "  \"context_size\": 512,\n"
    "  \"gpu_layers\": 99,\n"
    "  \"device\": \"auto\",\n"
    "  \"extra_terms\": [],\n"
    "  \"openai_compat\": {\n"
    "    \"api_base\": \"https://api.deepseek.com/v1\",\n"
    "    \"api_key\": \"\",\n"
    "    \"model\": \"deepseek-chat\"\n"
    "  }\n"
    "}\n";

}  // namespace

WeaselAiEngine::WeaselAiEngine() {
  last_used_epoch_.store(NowEpochSec());
}

WeaselAiEngine::~WeaselAiEngine() {
  Stop();
}

fs::path WeaselAiEngine::InstallDir() const {
  WCHAR exe_path[MAX_PATH] = {0};
  GetModuleFileNameW(GetModuleHandle(NULL), exe_path, _countof(exe_path));
  return fs::path(exe_path).remove_filename();
}

fs::path WeaselAiEngine::UserAiDir() const {
  return WeaselUserDataPath() / L"ai_engine";
}

fs::path WeaselAiEngine::SharedAiDir() const {
  return InstallDir() / L"ai_engine";
}

void WeaselAiEngine::LogLine(const std::string& msg) const {
  try {
    fs::path log_path = UserAiDir() / L"bridge.log";
    std::ofstream out(log_path, std::ios::app | std::ios::binary);
    if (!out)
      return;
    std::time_t t = std::time(nullptr);
    std::tm tm_val{};
    localtime_s(&tm_val, &t);
    char ts[32];
    std::strftime(ts, sizeof(ts), "%Y-%m-%d %H:%M:%S", &tm_val);
    out << "[" << ts << "] " << msg << "\n";
  } catch (...) {
  }
}

void WeaselAiEngine::EnsureUserSetup() {
  std::error_code ec;
  fs::path user_ai = UserAiDir();
  fs::create_directories(user_ai / L"models", ec);
  fs::create_directories(user_ai / L"sft_dataset", ec);

  fs::path cfg_path = user_ai / L"config.json";
  if (!fs::exists(cfg_path, ec)) {
    fs::path tpl = SharedAiDir() / L"defaults" / L"config.json";
    if (fs::exists(tpl, ec)) {
      fs::copy_file(tpl, cfg_path, fs::copy_options::skip_existing, ec);
    } else {
      std::ofstream out(cfg_path, std::ios::binary);
      if (out)
        out << kDefaultConfigJson;
    }
  }
}

void WeaselAiEngine::Start() {
  if (running_.load())
    return;

  EnsureUserSetup();
  ReloadConfigIfNeeded(true);

  singleton_mutex_ = CreateMutexW(NULL, FALSE, kBridgeMutexName);
  if (GetLastError() == ERROR_ALREADY_EXISTS) {
    LogLine(
        "External Rime AI bridge mutex already held; skipping in-process pipe "
        "server.");
    if (singleton_mutex_) {
      CloseHandle(singleton_mutex_);
      singleton_mutex_ = NULL;
    }
    return;
  }

  stop_event_ = CreateEventW(NULL, TRUE, FALSE, NULL);
  running_.store(true);
  pipe_thread_ = std::thread(&WeaselAiEngine::PipeServerLoop, this);
  watchdog_thread_ = std::thread(&WeaselAiEngine::IdleWatchdogLoop, this);
  LogLine("Native C++ WeaselAiEngine started (0 MB idle VRAM).");
}

void WeaselAiEngine::Stop() {
  if (!running_.exchange(false))
    return;

  if (stop_event_) {
    SetEvent(stop_event_);
  }
  if (pipe_thread_.joinable()) {
    pipe_thread_.join();
  }
  if (watchdog_thread_.joinable()) {
    watchdog_thread_.join();
  }
  StopLlamaServer();

  if (stop_event_) {
    CloseHandle(stop_event_);
    stop_event_ = NULL;
  }
  if (singleton_mutex_) {
    CloseHandle(singleton_mutex_);
    singleton_mutex_ = NULL;
  }
  LogLine("Native C++ WeaselAiEngine stopped.");
}

void WeaselAiEngine::OpenOrCreateConfig() {
  EnsureUserSetup();
  fs::path cfg_path = UserAiDir() / L"config.json";
  ShellExecuteW(NULL, L"open", L"notepad.exe", cfg_path.wstring().c_str(), NULL,
                SW_SHOWNORMAL);
}

void WeaselAiEngine::LaunchModelDownloader() {
  EnsureUserSetup();
  fs::path script = SharedAiDir() / L"setup_ai_model.ps1";
  if (!fs::exists(script)) {
    script = UserAiDir() / L"setup_ai_model.ps1";
  }
  if (!fs::exists(script)) {
    MessageBoxW(
        NULL,
        L"\u672a\u627e\u5230 setup_ai_model.ps1 \u811a\u672c\uff0c\u8bf7\u68c0"
        L"\u67e5\u7a0b\u5e8f\u5b89\u88c5\u76ee\u5f55\u4e0b\u7684 "
        L"ai_engine\u3002",
        L"\u5c0f\u72fc\u6beb AI \u52a9\u624b", MB_ICONWARNING | MB_OK);
    return;
  }
  std::wstring args =
      L"-NoProfile -ExecutionPolicy Bypass -File \"" + script.wstring() + L"\"";
  ShellExecuteW(NULL, L"open", L"powershell.exe", args.c_str(),
                UserAiDir().wstring().c_str(), SW_SHOWNORMAL);
}

void WeaselAiEngine::FreeVramNow() {
  StopLlamaServer();
  LogLine("Manual VRAM release triggered from tray menu.");
}

void WeaselAiEngine::LaunchPersonalSft() {
  EnsureUserSetup();
  std::error_code ec;
  fs::path user_ai = UserAiDir();
  fs::path shared_ai = SharedAiDir();

  if (fs::exists(shared_ai / L"sft", ec)) {
    fs::create_directories(user_ai / L"sft", ec);
    for (const auto& entry : fs::directory_iterator(shared_ai / L"sft", ec)) {
      if (entry.is_regular_file()) {
        fs::copy_file(entry.path(), user_ai / L"sft" / entry.path().filename(),
                      fs::copy_options::overwrite_existing, ec);
      }
    }
    for (const auto& py_name :
         {L"rime_ai_bridge.py", L"concept_extractor.py"}) {
      if (fs::exists(shared_ai / py_name, ec)) {
        fs::copy_file(shared_ai / py_name, user_ai / py_name,
                      fs::copy_options::overwrite_existing, ec);
      }
    }
  }

  fs::path run_bat = user_ai / L"sft" / L"run_sft.bat";
  if (!fs::exists(run_bat, ec)) {
    MessageBoxW(NULL,
                L"\u672a\u627e\u5230\u4e2a\u4eba\u5fae\u8c03\u811a\u672c "
                L"ai_engine\\sft\\run_sft.bat\u3002",
                L"\u5c0f\u72fc\u6beb AI \u52a9\u624b", MB_ICONWARNING | MB_OK);
    return;
  }

  StopLlamaServer();
  ShellExecuteW(NULL, L"open", run_bat.wstring().c_str(), NULL,
                (user_ai / L"sft").wstring().c_str(), SW_SHOWNORMAL);
}

void WeaselAiEngine::ReloadConfigIfNeeded(bool force) {
  std::error_code ec;
  fs::path cfg_path = UserAiDir() / L"config.json";
  if (!fs::exists(cfg_path, ec))
    return;
  auto mtime = fs::last_write_time(cfg_path, ec);
  if (ec)
    return;

  std::lock_guard<std::mutex> lock(cfg_mutex_);
  if (!force && mtime == cfg_mtime_)
    return;
  cfg_mtime_ = mtime;

  std::ifstream in(cfg_path, std::ios::binary);
  if (!in)
    return;
  std::string raw((std::istreambuf_iterator<char>(in)),
                  std::istreambuf_iterator<char>());

  AiConfig next;
  JsonGetBool(raw, "enabled", &next.enabled);
  JsonGetString(raw, "provider", &next.provider);
  JsonGetInt(raw, "port", &next.port);
  JsonGetInt(raw, "idle_timeout_sec", &next.idle_timeout_sec);
  JsonGetInt(raw, "context_size", &next.context_size);
  JsonGetInt(raw, "gpu_layers", &next.gpu_layers);
  JsonGetString(raw, "device", &next.device);
  next.extra_terms = JsonGetStringArray(raw, "extra_terms");

  size_t oc_pos = FindJsonKeyValuePos(raw, "openai_compat");
  if (oc_pos != std::string::npos) {
    JsonGetString(raw, "api_base", &next.api_base, oc_pos);
    JsonGetString(raw, "api_key", &next.api_key, oc_pos);
    JsonGetString(raw, "model", &next.api_model, oc_pos);
  }
  config_ = std::move(next);
  vocab_loaded_ = false;
}

void WeaselAiEngine::LoadVocabOnce() {
  std::lock_guard<std::mutex> lock(cfg_mutex_);
  if (vocab_loaded_)
    return;

  valid_syllables_.clear();
  english_words_.clear();
  ssh_hosts_.clear();
  tech_words_.clear();

  static const char* kInitials[] = {"zh", "ch", "sh", "b", "p", "m", "f", "d",
                                    "t",  "n",  "l",  "g", "k", "h", "j", "q",
                                    "x",  "r",  "z",  "c", "s", "y", "w", ""};
  static const char* kFinals[] = {
      "iang", "iong", "uang", "ang", "eng", "ing", "ong", "iao", "ian",
      "uai",  "uan",  "ai",   "ei",  "ui",  "ao",  "ou",  "iu",  "ie",
      "ue",   "ve",   "er",   "an",  "en",  "in",  "un",  "vn",  "ia",
      "ua",   "uo",   "a",    "o",   "e",   "i",   "u",   "v"};

  std::error_code ec;
  fs::path dict8105 = WeaselUserDataPath() / L"cn_dicts" / L"8105.dict.yaml";
  if (!fs::exists(dict8105, ec)) {
    dict8105 = WeaselSharedDataPath() / L"cn_dicts" / L"8105.dict.yaml";
  }
  if (fs::exists(dict8105, ec)) {
    std::ifstream f(dict8105, std::ios::binary);
    std::string line;
    while (std::getline(f, line)) {
      if (line.empty() || line[0] == '#')
        continue;
      size_t t1 = line.find('\t');
      if (t1 == std::string::npos)
        continue;
      size_t t2 = line.find('\t', t1 + 1);
      std::string col = (t2 == std::string::npos)
                            ? line.substr(t1 + 1)
                            : line.substr(t1 + 1, t2 - t1 - 1);
      for (const auto& s : SplitWhitespace(col)) {
        std::string low = ToLowerAscii(s);
        if (IsAllAlphaAscii(low)) {
          valid_syllables_.insert(low);
          std::string u_ver = low;
          std::replace(u_ver.begin(), u_ver.end(), 'v', 'u');
          valid_syllables_.insert(u_ver);
        }
      }
    }
  }
  if (valid_syllables_.size() < 300) {
    for (const char* ini : kInitials) {
      for (const char* fin : kFinals) {
        std::string s = std::string(ini) + fin;
        if (!s.empty())
          valid_syllables_.insert(s);
      }
    }
  }

  fs::path en_dict = WeaselUserDataPath() / L"en_dicts" / L"en.dict.yaml";
  if (!fs::exists(en_dict, ec)) {
    en_dict = WeaselSharedDataPath() / L"en_dicts" / L"en.dict.yaml";
  }
  if (fs::exists(en_dict, ec)) {
    std::ifstream f(en_dict, std::ios::binary);
    std::string line;
    while (std::getline(f, line)) {
      if (line.empty() || line[0] == '#')
        continue;
      size_t t1 = line.find('\t');
      if (t1 == std::string::npos)
        continue;
      std::string w = ToLowerAscii(TrimAscii(line.substr(0, t1)));
      if (w.size() >= 5 && IsAllAlphaAscii(w) &&
          valid_syllables_.find(w) == valid_syllables_.end()) {
        english_words_.insert(w);
      }
    }
  }

  WCHAR home_buf[MAX_PATH] = {0};
  if (ExpandEnvironmentStringsW(L"%USERPROFILE%\\.ssh\\config", home_buf,
                                _countof(home_buf)) > 0) {
    fs::path ssh_cfg(home_buf);
    if (fs::exists(ssh_cfg, ec)) {
      std::ifstream f(ssh_cfg, std::ios::binary);
      std::string line;
      while (std::getline(f, line)) {
        std::string s = TrimAscii(line);
        if (s.size() > 5 && s[0] != '#' &&
            ToLowerAscii(s.substr(0, 5)) == "host ") {
          auto toks = SplitWhitespace(s);
          for (size_t i = 1; i < toks.size(); ++i) {
            const auto& alias = toks[i];
            if (alias.find_first_of("*?!") == std::string::npos) {
              ssh_hosts_.insert(ToLowerAscii(alias));
            }
          }
        }
      }
    }
  }

  static const char* kBuiltinTech[] = {
      "python", "git",    "rebase", "commit", "merge",   "branch", "push",
      "pull",   "stash",  "clone",  "docker", "compose", "http",   "https",
      "tcp",    "udp",    "ssh",    "scp",    "sftp",    "ssl",    "api",
      "rest",   "json",   "yaml",   "xml",    "html",    "css",    "sql",
      "mysql",  "redis",  "nginx",  "linux",  "windows", "macos",  "ubuntu",
      "debian", "centos", "arch",   "port",   "host",    "server", "local",
      "remote", "proxy",  "bug",    "debug",  "verbose", "trace",  "info",
      "warn",   "error",  "fix",    "code",   "cursor",  "vscode", "zed",
      "node",   "npm",    "pnpm",   "yarn",   "react",   "vue",    "rust",
      "golang", "java",   "conda",  "pip",    "pytest",  "cuda",   "vulkan",
      "gpu",    "cpu",    "llm",    "sft",    "lora",    "qlora",  "gguf",
      "vram",   "token",  "readme", "curl",   "wget",    "kill",   "grep",
      "find",   "chmod",  "chown",  "sudo",   "kubectl", "ollama", "qwen"};
  for (const char* w : kBuiltinTech) {
    if (valid_syllables_.find(w) == valid_syllables_.end())
      tech_words_.insert(w);
  }
  for (const auto& h : ssh_hosts_) {
    if (valid_syllables_.find(h) == valid_syllables_.end())
      tech_words_.insert(h);
  }
  for (const auto& ex : config_.extra_terms) {
    std::string low = ToLowerAscii(TrimAscii(ex));
    if (!low.empty() && valid_syllables_.find(low) == valid_syllables_.end())
      tech_words_.insert(low);
  }

  vocab_loaded_ = true;
}

void WeaselAiEngine::ReloadPersonalMemoryIfNeeded() {
  std::error_code ec;
  fs::path raw_log = UserAiDir() / L"sft_dataset" / L"raw_events.jsonl";
  if (!fs::exists(raw_log, ec))
    return;
  auto mtime = fs::last_write_time(raw_log, ec);
  if (ec)
    return;

  std::lock_guard<std::mutex> lock(mem_mutex_);
  if (mtime == mem_mtime_)
    return;
  mem_mtime_ = mtime;

  std::ifstream f(raw_log, std::ios::binary);
  if (!f)
    return;

  std::unordered_map<std::string, PersonalEntry> dedup;
  std::vector<std::string> order;
  std::string line;
  while (std::getline(f, line)) {
    line = TrimAscii(line);
    if (line.empty())
      continue;
    std::string ev;
    JsonGetString(line, "event", &ev);
    if (ev == "fluency_anchor")
      continue;
    PersonalEntry e;
    if (!JsonGetString(line, "mode", &e.mode))
      e.mode = "@";
    JsonGetString(line, "raw", &e.raw);
    std::string draft;
    JsonGetString(line, "draft", &draft);
    JsonGetString(line, "target", &e.target);
    if (e.raw.empty() || e.target.empty())
      continue;
    e.src = draft.empty() ? e.raw : draft;
    e.bigrams = MakeUtf8Bigrams(draft + e.raw);
    std::string key = e.mode + "\t" + ToLowerAscii(e.raw);
    if (dedup.find(key) == dedup.end())
      order.push_back(key);
    dedup[key] = std::move(e);
  }

  personal_entries_.clear();
  size_t start_idx = order.size() > 500 ? order.size() - 500 : 0;
  for (size_t i = start_idx; i < order.size(); ++i) {
    personal_entries_.push_back(std::move(dedup[order[i]]));
  }
}

fs::path WeaselAiEngine::FindLlamaServerExe() const {
  std::error_code ec;
  for (const fs::path& base :
       {UserAiDir() / L"llama", SharedAiDir() / L"llama"}) {
    if (!fs::exists(base, ec))
      continue;
    for (const auto& entry : fs::recursive_directory_iterator(base, ec)) {
      if (entry.is_regular_file()) {
        std::wstring fname = entry.path().filename().wstring();
        std::transform(fname.begin(), fname.end(), fname.begin(), ::towlower);
        if (fname == L"llama-server.exe")
          return entry.path();
      }
    }
  }
  return {};
}

fs::path WeaselAiEngine::FindModelGguf() const {
  std::error_code ec;
  static const wchar_t* kPreferred[] = {
      L"Qwen3.5-0.8B-personal-Q4_K_M.gguf",
      L"Qwen3.5-0.8B-Q4_K_M.gguf",
      L"Qwen3.5-2B-Q4_K_M.gguf",
  };
  for (const fs::path& dir :
       {UserAiDir() / L"models", SharedAiDir() / L"models"}) {
    if (!fs::exists(dir, ec))
      continue;
    for (const wchar_t* name : kPreferred) {
      fs::path p = dir / name;
      if (fs::exists(p, ec))
        return p;
    }
    for (const auto& entry : fs::directory_iterator(dir, ec)) {
      if (entry.is_regular_file() && entry.path().extension() == L".gguf") {
        return entry.path();
      }
    }
  }
  return {};
}

bool WeaselAiEngine::IsLlamaHealthy(int port) const {
  HINTERNET h_session =
      WinHttpOpen(L"WeaselAiEngine/1.0", WINHTTP_ACCESS_TYPE_NO_PROXY,
                  WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0);
  if (!h_session)
    return false;
  WinHttpSetTimeouts(h_session, 400, 400, 400, 400);
  HINTERNET h_connect = WinHttpConnect(h_session, L"127.0.0.1",
                                       static_cast<INTERNET_PORT>(port), 0);
  bool ok = false;
  if (h_connect) {
    HINTERNET h_req =
        WinHttpOpenRequest(h_connect, L"GET", L"/health", NULL,
                           WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES, 0);
    if (h_req) {
      if (WinHttpSendRequest(h_req, WINHTTP_NO_ADDITIONAL_HEADERS, 0,
                             WINHTTP_NO_REQUEST_DATA, 0, 0, 0) &&
          WinHttpReceiveResponse(h_req, NULL)) {
        DWORD status = 0;
        DWORD sz = sizeof(status);
        if (WinHttpQueryHeaders(
                h_req, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
                WINHTTP_HEADER_NAME_BY_INDEX, &status, &sz,
                WINHTTP_NO_HEADER_INDEX)) {
          ok = (status == 200);
        }
      }
      WinHttpCloseHandle(h_req);
    }
    WinHttpCloseHandle(h_connect);
  }
  WinHttpCloseHandle(h_session);
  return ok;
}

bool WeaselAiEngine::EnsureLlamaStartedAsync() {
  last_used_epoch_.store(NowEpochSec());
  AiConfig cfg;
  {
    std::lock_guard<std::mutex> lock(cfg_mutex_);
    cfg = config_;
  }
  if (cfg.provider == "openai_compat")
    return true;

  {
    std::lock_guard<std::mutex> lock(llama_mutex_);
    if (llama_ready_.load() && llama_process_ != NULL) {
      DWORD code = 0;
      if (GetExitCodeProcess(llama_process_, &code) && code == STILL_ACTIVE)
        return true;
      CloseHandle(llama_process_);
      llama_process_ = NULL;
      llama_ready_.store(false);
    }
    if (!llama_starting_.load()) {
      llama_starting_.store(true);
      std::thread(&WeaselAiEngine::StartLlamaWorker, this).detach();
    }
  }
  return false;
}

void WeaselAiEngine::StartLlamaWorker() {
  struct Guard {
    std::atomic<bool>& flag;
    ~Guard() { flag.store(false); }
  } guard{llama_starting_};

  AiConfig cfg;
  {
    std::lock_guard<std::mutex> lock(cfg_mutex_);
    cfg = config_;
  }

  fs::path exe = FindLlamaServerExe();
  fs::path model = FindModelGguf();
  if (exe.empty() || model.empty()) {
    LogLine("Missing llama-server.exe or GGUF model.");
    return;
  }

  if (IsLlamaHealthy(cfg.port)) {
    llama_ready_.store(true);
    return;
  }

  std::wstringstream cmd;
  cmd << L"\"" << exe.wstring() << L"\"" << L" -m \"" << model.wstring()
      << L"\"" << L" --host 127.0.0.1 --port " << cfg.port << L" -ngl "
      << cfg.gpu_layers << L" -c " << cfg.context_size
      << L" --reasoning-budget 0 --parallel 1";
  std::string dev = TrimAscii(cfg.device);
  if (!dev.empty() && ToLowerAscii(dev) != "auto") {
    cmd << L" --device " << u8tow(dev) << L" --split-mode none";
  }

  std::wstring cmd_str = cmd.str();
  std::vector<wchar_t> mutable_cmd(cmd_str.begin(), cmd_str.end());
  mutable_cmd.push_back(L'\0');

  STARTUPINFOW si{};
  si.cb = sizeof(si);
  PROCESS_INFORMATION pi{};
  std::wstring work_dir = exe.parent_path().wstring();
  BOOL created =
      CreateProcessW(NULL, mutable_cmd.data(), NULL, NULL, FALSE,
                     CREATE_NO_WINDOW, NULL, work_dir.c_str(), &si, &pi);
  if (!created) {
    LogLine("CreateProcessW failed for llama-server.exe.");
    return;
  }
  CloseHandle(pi.hThread);
  {
    std::lock_guard<std::mutex> lock(llama_mutex_);
    if (llama_process_)
      CloseHandle(llama_process_);
    llama_process_ = pi.hProcess;
  }

  for (int i = 0; i < 100 && running_.load(); ++i) {
    DWORD exit_code = 0;
    if (GetExitCodeProcess(pi.hProcess, &exit_code) &&
        exit_code != STILL_ACTIVE) {
      LogLine("llama-server exited early.");
      return;
    }
    if (IsLlamaHealthy(cfg.port)) {
      llama_ready_.store(true);
      LogLine("llama-server ready: " + wtou8(model.filename().wstring()));
      return;
    }
    if (stop_event_ && WaitForSingleObject(stop_event_, 200) == WAIT_OBJECT_0) {
      return;
    }
  }
}

void WeaselAiEngine::StopLlamaServer() {
  std::lock_guard<std::mutex> lock(llama_mutex_);
  llama_ready_.store(false);
  if (llama_process_ != NULL) {
    TerminateProcess(llama_process_, 0);
    WaitForSingleObject(llama_process_, 1500);
    CloseHandle(llama_process_);
    llama_process_ = NULL;
    LogLine("llama-server stopped and VRAM freed.");
  }
}

void WeaselAiEngine::IdleWatchdogLoop() {
  while (running_.load()) {
    if (stop_event_ &&
        WaitForSingleObject(stop_event_, 15000) == WAIT_OBJECT_0) {
      break;
    }
    int timeout_sec = 180;
    {
      std::lock_guard<std::mutex> lock(cfg_mutex_);
      timeout_sec = config_.idle_timeout_sec;
    }
    if (timeout_sec > 0 && llama_ready_.load() &&
        (NowEpochSec() - last_used_epoch_.load() > timeout_sec)) {
      LogLine("Idle timeout reached; unloading local AI model from VRAM.");
      StopLlamaServer();
    }
  }
}

std::string WeaselAiEngine::SegmentAlpha(const std::string& chunk) const {
  std::string low = ToLowerAscii(chunk);
  const size_t n = low.size();
  struct Step {
    double cost = 1e12;
    size_t next_len = 1;
    std::string token;
    bool valid = false;
  };
  std::vector<Step> dp(n + 1);
  dp[n] = {0.0, 0, "", true};

  for (size_t idx = n; idx > 0; --idx) {
    size_t i = idx - 1;
    Step best;

    size_t max_t = (std::min)(static_cast<size_t>(16), n - i);
    for (size_t len = max_t; len >= 3; --len) {
      std::string sub = low.substr(i, len);
      if (tech_words_.find(sub) != tech_words_.end() && dp[i + len].valid) {
        double w = (ssh_hosts_.find(sub) != ssh_hosts_.end()) ? 0.6 : 0.9;
        double c = dp[i + len].cost + w;
        if (!best.valid || c < best.cost) {
          best = {c, len, chunk.substr(i, len), true};
        }
      }
    }

    size_t max_e = (std::min)(static_cast<size_t>(14), n - i);
    for (size_t len = max_e; len >= 5; --len) {
      std::string sub = low.substr(i, len);
      if (english_words_.find(sub) != english_words_.end() &&
          dp[i + len].valid) {
        double c = dp[i + len].cost + 2.2;
        if (!best.valid || c < best.cost) {
          best = {c, len, chunk.substr(i, len), true};
        }
      }
    }

    size_t max_p = (std::min)(static_cast<size_t>(6), n - i);
    for (size_t len = max_p; len >= 1; --len) {
      std::string sub = low.substr(i, len);
      if (valid_syllables_.find(sub) != valid_syllables_.end() &&
          dp[i + len].valid) {
        double pen = (len >= 2) ? 1.0 : (sub == "o" ? 2.8 : 2.0);
        double c = dp[i + len].cost + pen;
        if (!best.valid || c < best.cost) {
          best = {c, len, sub, true};
        }
      }
      if (len == 1)
        break;
    }

    double thresh = dp[i + 1].valid ? dp[i + 1].cost + 4.0 : 999.0;
    if (!best.valid || best.cost > thresh) {
      for (size_t len = max_p; len >= 3; --len) {
        std::string sub = low.substr(i, len);
        for (size_t k = 0; k + 1 < sub.size(); ++k) {
          std::string swapped = sub;
          std::swap(swapped[k], swapped[k + 1]);
          if (valid_syllables_.find(swapped) != valid_syllables_.end() &&
              dp[i + len].valid) {
            double c = dp[i + len].cost + 2.1;
            if (!best.valid || c < best.cost) {
              best = {c, len, swapped, true};
            }
          }
        }
      }
    }

    if (dp[i + 1].valid) {
      double c = dp[i + 1].cost + 5.0;
      if (!best.valid || c < best.cost) {
        best = {c, 1, chunk.substr(i, 1), true};
      }
    }
    dp[i] = std::move(best);
  }

  if (!dp[0].valid)
    return chunk;
  std::string out;
  size_t pos = 0;
  while (pos < n && dp[pos].valid && dp[pos].next_len > 0) {
    if (!out.empty())
      out.push_back(' ');
    out += dp[pos].token;
    pos += dp[pos].next_len;
  }
  return out;
}

std::string WeaselAiEngine::SegmentPinyin(const std::string& raw) const {
  std::vector<std::string> out;
  size_t i = 0;
  while (i < raw.size()) {
    char c = raw[i];
    if (c == '\'' || c == ' ') {
      ++i;
      continue;
    }
    if (c == ',') {
      out.push_back(u8"\uff0c");
      ++i;
    } else if (c == ';') {
      out.push_back(u8"\uff1b");
      ++i;
    } else if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')) {
      size_t j = i;
      while (j < raw.size() && ((raw[j] >= 'a' && raw[j] <= 'z') ||
                                (raw[j] >= 'A' && raw[j] <= 'Z'))) {
        ++j;
      }
      std::string tok = raw.substr(i, j - i);
      if (IsAllUpperAscii(tok) && tok.size() <= 5)
        out.push_back(tok);
      else
        out.push_back(SegmentAlpha(tok));
      i = j;
    } else if (c >= '0' && c <= '9') {
      size_t j = i;
      while (j < raw.size() && raw[j] >= '0' && raw[j] <= '9')
        ++j;
      out.push_back(raw.substr(i, j - i));
      i = j;
    } else {
      size_t j = i + 1;
      while (j < raw.size() && raw[j] != ',' && raw[j] != ';' &&
             raw[j] != '\'' &&
             !((raw[j] >= 'a' && raw[j] <= 'z') ||
               (raw[j] >= 'A' && raw[j] <= 'Z') ||
               (raw[j] >= '0' && raw[j] <= '9'))) {
        ++j;
      }
      std::string t = TrimAscii(raw.substr(i, j - i));
      if (!t.empty())
        out.push_back(t);
      i = j;
    }
  }
  std::string res;
  for (size_t k = 0; k < out.size(); ++k) {
    if (k > 0)
      res.push_back(' ');
    res += out[k];
  }
  return res;
}

WeaselAiEngine::ConceptInfo WeaselAiEngine::ExtractConcepts(
    const std::string& mode,
    const std::string& /*raw*/,
    const std::string& segmented,
    const std::string& draft) {
  ConceptInfo info;
  std::string combined = TrimAscii(draft + " " + segmented);
  std::string low_comb = ToLowerAscii(combined);

  auto tokens = SplitWhitespace(segmented);
  for (const auto& t : tokens) {
    std::string low = ToLowerAscii(t);
    if (ssh_hosts_.find(low) != ssh_hosts_.end()) {
      if (std::find(info.hosts.begin(), info.hosts.end(), t) ==
          info.hosts.end()) {
        info.hosts.push_back(t);
      }
    } else if (t.size() >= 2 && IsAllAlphaAscii(t.substr(0, 1)) &&
               valid_syllables_.find(low) == valid_syllables_.end()) {
      if (std::find(info.tech_entities.begin(), info.tech_entities.end(), t) ==
          info.tech_entities.end()) {
        info.tech_entities.push_back(t);
      }
    }
  }

  info.port = FindFirstPortNumber(combined);

  info.domain = "general";
  if (!info.hosts.empty() &&
      ContainsAny(low_comb, {u8"\u4e0a\u4f20", u8"\u4e0b\u8f7d", "scp",
                             u8"\u4f20\u5230", u8"\u62f7\u8d1d"})) {
    info.domain = "scp";
  } else if (!info.hosts.empty() ||
             ContainsAny(low_comb, {"ssh", u8"\u8fdc\u7a0b\u8fde\u63a5",
                                    u8"\u767b\u5f55"})) {
    info.domain = "ssh";
  } else if (ContainsAny(low_comb,
                         {"git", u8"\u63d0\u4ea4", u8"\u5206\u652f",
                          u8"\u53d8\u57fa", u8"\u6682\u5b58", u8"\u56de\u6eda",
                          u8"\u64a4\u9500\u63d0\u4ea4", "commit", "rebase",
                          "branch", "stash"})) {
    info.domain = "git";
  } else if (ContainsAny(low_comb, {"docker", u8"\u5bb9\u5668",
                                    u8"\u955c\u50cf", "compose"})) {
    info.domain = "docker";
  } else if (ContainsAny(low_comb, {u8"\u7aef\u53e3", u8"\u5360\u7528",
                                    u8"\u8fdb\u7a0b", u8"\u76d1\u542c", "port",
                                    "netstat", "ping", "curl"})) {
    info.domain = "network";
  } else if (ContainsAny(low_comb, {u8"\u76ee\u5f55", u8"\u6587\u4ef6\u5939",
                                    u8"\u67e5\u627e\u6587\u4ef6",
                                    u8"\u6743\u9650", u8"\u538b\u7f29",
                                    u8"\u89e3\u538b", u8"\u65e5\u5fd7"})) {
    info.domain = "file_ops";
  } else if (ContainsAny(low_comb, {"python", u8"\u865a\u62df\u73af\u5883",
                                    "pip", "pytest", "conda"})) {
    info.domain = "python";
  }

  bool has_debug = ContainsAny(
      low_comb, {"debug", "verbose", u8"\u8c03\u8bd5", u8"\u8be6\u7ec6",
                 u8"\u6392\u9519", "kai qi debug"});
  bool has_custom_port =
      !info.port.empty() &&
      ContainsAny(low_comb, {u8"\u7aef\u53e3", "duan kou", "port"});
  bool has_bg = ContainsAny(
      low_comb, {u8"\u540e\u53f0", u8"\u9759\u9ed8",
                 u8"\u5b88\u62a4\u8fdb\u7a0b", "background", "daemon"});
  bool has_force = ContainsAny(
      low_comb, {u8"\u5f3a\u5236", u8"\u5f3a\u6740", "force", "qiang zhi"});
  bool has_recursive =
      ContainsAny(low_comb, {u8"\u9012\u5f52", u8"\u6574\u4e2a\u76ee\u5f55",
                             u8"\u5b50\u76ee\u5f55", "recursive"});

  std::vector<std::string> mod_tags;
  if (has_debug) {
    mod_tags.push_back(info.domain == "ssh" ? "VERBOSE_DEBUG(-v)"
                                            : "VERBOSE_DEBUG(--verbose/-v)");
  }
  if (has_custom_port) {
    mod_tags.push_back(info.domain == "ssh"
                           ? ("CUSTOM_PORT(-p " + info.port + ")")
                           : ("CUSTOM_PORT(" + info.port + ")"));
  }
  if (has_bg)
    mod_tags.push_back(info.domain == "ssh" ? "BACKGROUND(-fN)"
                                            : "BACKGROUND(-d)");
  if (has_force)
    mod_tags.push_back("FORCE(-f)");
  if (has_recursive)
    mod_tags.push_back("RECURSIVE(-r)");

  if (mode == "sh") {
    std::string target_host = info.hosts.empty() ? "" : info.hosts[0];
    if (target_host.empty() && info.domain == "ssh") {
      for (const auto& t : info.tech_entities) {
        std::string l = ToLowerAscii(t);
        if (l != "ssh" && l != "debug" && l != "verbose" && l != "port" &&
            l != "mode" && l != "sudo") {
          target_host = t;
          break;
        }
      }
    }
    if (info.domain == "ssh" && !target_host.empty()) {
      std::string flags;
      if (has_debug)
        flags += "-v ";
      if (has_custom_port)
        flags += "-p " + info.port + " ";
      if (has_bg)
        flags += "-fN ";
      info.rule_candidates.push_back("ssh " + flags + target_host);
      if (has_debug) {
        std::string flags_vvv = flags;
        size_t pos = flags_vvv.find("-v ");
        if (pos != std::string::npos)
          flags_vvv.replace(pos, 3, "-vvv ");
        info.rule_candidates.push_back("ssh " + flags_vvv + target_host);
      }
    }
  }

  ReloadPersonalMemoryIfNeeded();
  std::vector<std::pair<std::string, std::string>> personal_hits;
  {
    auto q_bg = MakeUtf8Bigrams(combined);
    if (!q_bg.empty()) {
      std::lock_guard<std::mutex> lock(mem_mutex_);
      std::vector<std::pair<double, const PersonalEntry*>> scored;
      for (const auto& e : personal_entries_) {
        if (e.mode != mode || e.bigrams.empty())
          continue;
        size_t inter = 0;
        for (const auto& b : q_bg) {
          if (e.bigrams.find(b) != e.bigrams.end())
            ++inter;
        }
        size_t uni = q_bg.size() + e.bigrams.size() - inter;
        double score = uni > 0 ? static_cast<double>(inter) / uni : 0.0;
        if (score >= 0.28)
          scored.push_back({score, &e});
      }
      std::sort(scored.begin(), scored.end(),
                [](const auto& a, const auto& b) { return a.first > b.first; });
      for (size_t i = 0; i < (std::min)(static_cast<size_t>(2), scored.size());
           ++i) {
        personal_hits.push_back(
            {scored[i].second->src, scored[i].second->target});
      }
    }
  }

  std::vector<std::string> parts;
  if (info.domain != "general")
    parts.push_back(std::string(u8"\u9886\u57df=") + info.domain);
  if (!info.hosts.empty())
    parts.push_back(std::string(u8"SSH\u4e3b\u673a=") + info.hosts[0]);
  if (!info.port.empty())
    parts.push_back(std::string(u8"\u7aef\u53e3=") + info.port);
  if (!info.tech_entities.empty()) {
    std::string ents;
    for (size_t i = 0;
         i < (std::min)(static_cast<size_t>(5), info.tech_entities.size());
         ++i) {
      if (i > 0)
        ents.push_back(',');
      ents += info.tech_entities[i];
    }
    parts.push_back(std::string(u8"\u82f1\u6587\u5b9e\u4f53=") + ents);
  }
  if (!mod_tags.empty()) {
    std::string ms;
    for (size_t i = 0; i < mod_tags.size(); ++i) {
      if (i > 0)
        ms += "; ";
      ms += mod_tags[i];
    }
    parts.push_back(std::string(u8"\u6982\u5ff5\u53c2\u6570=") + ms);
  }
  if (!info.rule_candidates.empty()) {
    parts.push_back(std::string(u8"\u8bed\u6cd5\u69fd\u4f4d\u5408\u6210=") +
                    info.rule_candidates[0]);
  }
  if (!personal_hits.empty()) {
    std::string hs;
    for (size_t i = 0; i < personal_hits.size(); ++i) {
      if (i > 0)
        hs += "; ";
      hs += personal_hits[i].first + "->" + personal_hits[i].second;
    }
    parts.push_back(std::string(u8"\u4e2a\u4eba\u5386\u53f2\u504f\u597d=") +
                    hs);
  }

  if (!parts.empty()) {
    std::string joined;
    for (size_t i = 0; i < parts.size(); ++i) {
      if (i > 0)
        joined += " | ";
      joined += parts[i];
    }
    info.summary_tag =
        std::string(u8"\u3010\u6982\u5ff5\u63d0\u53d6: ") + joined + u8"\u3011";
  }
  return info;
}

std::vector<std::pair<std::string, std::string>> WeaselAiEngine::BuildMessages(
    const std::string& mode,
    const std::string& raw,
    const std::string& draft,
    const ConceptInfo& concepts) const {
  std::string cleaned = SegmentPinyin(raw);
  std::string prefix =
      concepts.summary_tag.empty() ? "" : (concepts.summary_tag + "\n");
  std::string both =
      draft.empty()
          ? (prefix + u8"\u62fc\u97f3\u4e0e\u82f1\u6587\u5206\u8bcd: " +
             cleaned)
          : (prefix + u8"\u62fc\u97f3\u4e0e\u82f1\u6587\u5206\u8bcd: " +
             cleaned + u8" | \u8f93\u5165\u6cd5\u521d\u7a3f: " + draft);

  if (mode == "@") {
    return {
        {"system",
         u8"\u4f60\u662f\u8f93\u5165\u6cd5\u6574\u6bb5\u7ea0\u9519\u5f15\u64ce"
         u8"\u3002\u5c06\u300e\u8f93\u5165\u6cd5\u521d\u7a3f\u300f\uff08\u53ef"
         u8"\u80fd\u5305\u542b\u9017\u53f7\u5206\u9694\u7684\u591a\u4e2a\u5206"
         u8"\u53e5\uff09\u4e2d\u4e0d\u901a\u987a\u7684\u540c\u97f3\u9519\u8bcd"
         u8"\u3001\u7b80\u62fc\u8bef\u62c6\u6216\u6309\u952e\u8bef\u89e6\u4fee"
         u8"\u6b63\u4e3a\u901a\u987a\u81ea\u7136\u7684\u7b80\u4f53\u4e2d\u6587"
         u8"\u6574\u53e5\uff08\u4e25\u683c\u4fdd\u7559\u53e5\u4e2d\u7684\u4e2d"
         u8"\u6587\u9017\u53f7\u300e\uff0c\u300f\u7ed3\u6784\u4e0e\u82f1\u6587"
         u8"\u5b9e\u4f53\u539f\u6837\uff0c\u4e0d\u8981\u51ed\u7a7a\u6dfb\u52a0"
         u8"\u65e0\u5173\u5185\u5bb9\uff09\u3002\u53ea\u8f93\u51fa1\u884c\u4fee"
         u8"\u6b63\u540e\u7684\u6574\u53e5\u3002"},
        {"user",
         u8"\u62fc\u97f3\u4e0e\u82f1\u6587\u5206\u8bcd: wo zai ben di bu shu "
         u8"le yi ge xiao mo xing | \u8f93\u5165\u6cd5\u521d\u7a3f: "
         u8"\u6211\u5728\u672c\u5730\u4e0d\u4f1a\u6570\u91cf\u800c\u4e00\u4e2a"
         u8"\u5c0f\u6a21\u578b"},
        {"assistant",
         u8"\u6211\u5728\u672c\u5730\u90e8\u7f72\u4e86\u4e00\u4e2a\u5c0f\u6a21"
         u8"\u578b"},
        {"user",
         u8"\u62fc\u97f3\u4e0e\u82f1\u6587\u5206\u8bcd: gan jue zhe ge ke yi "
         u8"kai yuan a \uff0c ying g hui you r xiang yong ba | "
         u8"\u8f93\u5165\u6cd5\u521d\u7a3f: "
         u8"\u611f\u89c9\u8fd9\u4e2a\u53ef\u4ee5"
         u8"\u5f00\u6e90\u554a\uff0c\u5e94\u8be5\u4f1a\u6709\u4eba\u60f3\u7528"
         u8"\u4e2a\u628a"},
        {"assistant",
         u8"\u611f\u89c9\u8fd9\u4e2a\u53ef\u4ee5\u5f00\u6e90\u554a\uff0c\u5e94"
         u8"\u8be5\u4f1a\u6709\u4eba\u60f3\u7528\u5427"},
        {"user",
         u8"\u3010\u6982\u5ff5\u63d0\u53d6: \u82f1\u6587\u5b9e\u4f53=lora\u3011"
         u8"\n\u62fc\u97f3\u4e0e\u82f1\u6587\u5206\u8bcd: ran hou ding qi lora "
         u8"| \u8f93\u5165\u6cd5\u521d\u7a3f: \u7136\u540e\u5b9a\u671f lora"},
        {"assistant", u8"\u7136\u540e\u5b9a\u671f LoRA"},
        {"user", both},
    };
  }
  if (mode == "fy") {
    return {
        {"system",
         u8"\u4f60\u662f\u8f93\u5165\u6cd5\u4e2d\u8bd1\u82f1\u5f15\u64ce\u3002"
         u8"\u7ed3\u5408\u6982\u5ff5\u63d0\u53d6\u4e2d\u7684\u82f1\u6587\u5b9e"
         u8"\u4f53\u4e0e\u521d\u7a3f\u542b\u4e49\uff0c\u8bd1\u4e3a2\u53e5\u5730"
         u8"\u9053\u82f1\u6587\uff08\u7528 ' | ' \u5206\u9694\uff09\uff0c\u53ea"
         u8"\u8f93\u51fa\u82f1\u6587\u3002"},
        {"user",
         u8"\u3010\u6982\u5ff5\u63d0\u53d6: \u82f1\u6587\u5b9e\u4f53=bug\u3011"
         u8"\n\u62fc\u97f3\u4e0e\u82f1\u6587\u5206\u8bcd: zhe ge bug yi jing "
         u8"xiu fu le | \u8f93\u5165\u6cd5\u521d\u7a3f: \u8fd9\u4e2a bug "
         u8"\u5df2\u7ecf\u4fee\u590d\u4e86"},
        {"assistant", "This bug has been fixed. | The bug has been resolved."},
        {"user", both},
    };
  }
  if (mode == "sh") {
    std::string intent = prefix + u8"\u64cd\u4f5c\u610f\u56fe: " +
                         (draft.empty() ? cleaned : draft);
    return {
        {"system",
         u8"\u4f60\u662f\u7ec8\u7aef\u547d\u4ee4\u751f\u6210\u52a9\u624b\u3002"
         u8"\u6839\u636e\u3010\u6982\u5ff5\u63d0\u53d6\u3011\u4e0e\u64cd\u4f5c"
         u8"\u610f\u56fe\uff0c\u53ea\u8f93\u51fa1\u52302\u6761\u53ef\u6267"
         u8"\u884c"
         u8"\u7eaf\u547d\u4ee4\uff08\u591a\u6761\u7528 ' || ' "
         u8"\u5206\u9694\uff09"
         u8"\uff0c\u4e25\u7981\u7167\u6284\u672a\u63d0\u53ca\u7684\u7aef\u53e3"
         u8"\u53f7\uff0c\u4e25\u7981\u53cd\u5f15\u53f7\u6216\u89e3\u91ca"
         u8"\u3002"},
        {"user",
         u8"\u3010\u6982\u5ff5\u63d0\u53d6: \u9886\u57df=network | \u7aef\u53e3"
         u8"=3306\u3011\n\u64cd\u4f5c\u610f\u56fe: \u67e5\u770b\u5360 3306 "
         u8"\u7aef\u53e3\u7684\u8fdb\u7a0b"},
        {"assistant",
         "netstat -ano | findstr :3306 || Get-NetTCPConnection -LocalPort "
         "3306"},
        {"user",
         u8"\u3010\u6982\u5ff5\u63d0\u53d6: \u9886\u57df=ssh | \u82f1\u6587"
         u8"\u5b9e\u4f53=mybox | \u6982\u5ff5\u53c2\u6570=VERBOSE_DEBUG(-v)"
         u8"\u3011\n\u64cd\u4f5c\u610f\u56fe: \u8fde\u63a5 mybox \u5e76\u4e14"
         u8"\u5f00\u542f debug \u6a21\u5f0f"},
        {"assistant", "ssh -v mybox"},
        {"user", intent},
    };
  }
  return {
      {"system",
       u8"\u4f60\u662f\u8f93\u5165\u6cd5\u6781\u901fAI\u52a9\u624b\u3002\u7ed3"
       u8"\u5408\u6982\u5ff5\u63d0\u53d6\u4e2d\u7684\u6280\u672f\u5b9e\u4f53"
       u8"\uff0c\u76f4\u63a5\u7ed9\u51fa30\u5b57\u4ee5\u5185\u53ef\u76f4\u63a5"
       u8"\u4e0a\u5c4f\u7684\u7cbe\u70bc\u7b80\u4f53\u4e2d\u6587\u56de\u7b54"
       u8"\uff0c\u4e0d\u8981\u5bd2\u6684\u3002"},
      {"user", both},
  };
}

bool WeaselAiEngine::CallChatCompletionHttp(
    const AiConfig& cfg,
    const std::vector<std::pair<std::string, std::string>>& messages,
    std::string* out_content,
    std::string* out_err) const {
  std::ostringstream body;
  body << "{\"messages\":[";
  for (size_t i = 0; i < messages.size(); ++i) {
    if (i > 0)
      body << ",";
    body << "{\"role\":\"" << JsonEscape(messages[i].first)
         << "\",\"content\":\"" << JsonEscape(messages[i].second) << "\"}";
  }
  body << "],\"temperature\":0.15,\"max_tokens\":72";
  if (cfg.provider == "openai_compat") {
    body << ",\"model\":\"" << JsonEscape(cfg.api_model) << "\"}";
  } else {
    body << ",\"top_p\":0.85,\"cache_prompt\":true,"
         << "\"chat_template_kwargs\":{\"enable_thinking\":false}}";
  }
  std::string payload = body.str();

  std::wstring url_w;
  if (cfg.provider == "openai_compat") {
    std::string base = TrimAscii(cfg.api_base);
    while (!base.empty() && base.back() == '/')
      base.pop_back();
    url_w = u8tow(base + "/chat/completions");
  } else {
    url_w = L"http://127.0.0.1:" + std::to_wstring(cfg.port) +
            L"/v1/chat/completions";
  }

  URL_COMPONENTS uc{};
  uc.dwStructSize = sizeof(uc);
  wchar_t host_buf[256] = {0};
  wchar_t path_buf[1024] = {0};
  uc.lpszHostName = host_buf;
  uc.dwHostNameLength = _countof(host_buf);
  uc.lpszUrlPath = path_buf;
  uc.dwUrlPathLength = _countof(path_buf);

  if (!WinHttpCrackUrl(url_w.c_str(), static_cast<DWORD>(url_w.size()), 0,
                       &uc)) {
    if (out_err)
      *out_err = "Invalid API URL";
    return false;
  }

  DWORD access_type = (cfg.provider == "openai_compat")
                          ? WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY
                          : WINHTTP_ACCESS_TYPE_NO_PROXY;
  HINTERNET h_session =
      WinHttpOpen(L"WeaselAiEngine/1.0", access_type, WINHTTP_NO_PROXY_NAME,
                  WINHTTP_NO_PROXY_BYPASS, 0);
  if (!h_session)
    return false;
  WinHttpSetTimeouts(h_session, 3000, 3000, 6000, 8000);

  HINTERNET h_connect = WinHttpConnect(h_session, host_buf, uc.nPort, 0);
  if (!h_connect) {
    WinHttpCloseHandle(h_session);
    return false;
  }

  DWORD req_flags =
      (uc.nScheme == INTERNET_SCHEME_HTTPS) ? WINHTTP_FLAG_SECURE : 0;
  HINTERNET h_req =
      WinHttpOpenRequest(h_connect, L"POST", path_buf, NULL, WINHTTP_NO_REFERER,
                         WINHTTP_DEFAULT_ACCEPT_TYPES, req_flags);
  if (!h_req) {
    WinHttpCloseHandle(h_connect);
    WinHttpCloseHandle(h_session);
    return false;
  }

  std::wstring headers = L"Content-Type: application/json\r\n";
  if (cfg.provider == "openai_compat" && !cfg.api_key.empty()) {
    headers += L"Authorization: Bearer " + u8tow(cfg.api_key) + L"\r\n";
  }

  bool ok = false;
  std::string resp_body;
  if (WinHttpSendRequest(
          h_req, headers.c_str(), static_cast<DWORD>(headers.size()),
          const_cast<char*>(payload.data()), static_cast<DWORD>(payload.size()),
          static_cast<DWORD>(payload.size()), 0) &&
      WinHttpReceiveResponse(h_req, NULL)) {
    DWORD status = 0;
    DWORD sz = sizeof(status);
    WinHttpQueryHeaders(
        h_req, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
        WINHTTP_HEADER_NAME_BY_INDEX, &status, &sz, WINHTTP_NO_HEADER_INDEX);
    DWORD avail = 0;
    while (WinHttpQueryDataAvailable(h_req, &avail) && avail > 0) {
      std::string chunk(avail, '\0');
      DWORD read_len = 0;
      if (!WinHttpReadData(h_req, chunk.data(), avail, &read_len))
        break;
      chunk.resize(read_len);
      resp_body += chunk;
    }
    if (status == 200) {
      size_t choices_pos = FindJsonKeyValuePos(resp_body, "choices");
      size_t msg_pos =
          (choices_pos != std::string::npos)
              ? FindJsonKeyValuePos(resp_body, "message", choices_pos)
              : 0;
      if (JsonGetString(resp_body, "content", out_content,
                        msg_pos != std::string::npos ? msg_pos : 0)) {
        ok = true;
      }
    } else if (out_err) {
      *out_err = "HTTP " + std::to_string(status);
    }
  }

  WinHttpCloseHandle(h_req);
  WinHttpCloseHandle(h_connect);
  WinHttpCloseHandle(h_session);
  return ok;
}

std::string WeaselAiEngine::QueryLlm(const std::string& mode,
                                     const std::string& raw,
                                     const std::string& draft) {
  ReloadConfigIfNeeded(false);
  LoadVocabOnce();

  AiConfig cfg;
  {
    std::lock_guard<std::mutex> lock(cfg_mutex_);
    cfg = config_;
  }
  if (!cfg.enabled) {
    return draft.empty() ? raw : draft;
  }

  std::string segmented = SegmentPinyin(raw);
  ConceptInfo concepts = ExtractConcepts(mode, raw, segmented, draft);
  std::vector<std::string> lines = concepts.rule_candidates;

  if (cfg.provider == "local") {
    if (FindLlamaServerExe().empty() || FindModelGguf().empty()) {
      if (!lines.empty())
        return lines[0];
      return u8"\U0001f4a1 \u8bf7\u53f3\u952e\u5c0f\u72fc\u6beb\u6258\u76d8"
             u8"\u56fe\u6807 -> AI\u52a9\u624b -> \u4e0b\u8f7d\u672c\u5730AI"
             u8"\u6a21\u578b";
    }
  } else if (cfg.api_key.empty()) {
    if (!lines.empty())
      return lines[0];
    return u8"\U0001f4a1 \u8bf7\u53f3\u952e\u6258\u76d8 -> AI\u52a9\u624b -> "
           u8"AI\u5f15\u64ce\u914d\u7f6e\uff0c\u586b\u5165 api_key";
  }

  if (!EnsureLlamaStartedAsync()) {
    for (int i = 0; i < 15 && running_.load(); ++i) {
      if (stop_event_ && WaitForSingleObject(stop_event_, 150) == WAIT_OBJECT_0)
        break;
      if (llama_ready_.load())
        break;
    }
    if (!llama_ready_.load()) {
      if (!lines.empty())
        return lines[0];
      return u8"\u23f3 \u672c\u5730AI\u6a21\u578b\u5524\u9192\u4e2d\uff0c"
             u8"\u8bf71\u79d2\u540e\u518d\u8bd5";
    }
  }

  std::string content;
  std::string err;
  auto msgs = BuildMessages(mode, raw, draft, concepts);
  if (!CallChatCompletionHttp(cfg, msgs, &content, &err)) {
    LogLine("LLM HTTP query error: " + err);
    if (cfg.provider == "local")
      llama_ready_.store(IsLlamaHealthy(cfg.port));
    if (!lines.empty())
      return lines[0];
    return u8"\u26a0\ufe0f AI\u63a8\u7406\u8d85\u65f6\uff0c\u8bf7\u91cd\u8bd5";
  }

  size_t think_end = content.find("</think>");
  if (think_end != std::string::npos) {
    content = content.substr(think_end + 8);
  }
  content = TrimAscii(content);

  std::string sep = (mode == "sh") ? "||" : "|";
  std::istringstream iss(content);
  std::string line;
  while (std::getline(iss, line)) {
    size_t arrow = line.find("=>");
    if (arrow != std::string::npos)
      line = line.substr(arrow + 2);
    auto parts = (mode == "fy" || mode == "sh")
                     ? SplitByDelimiter(line, sep)
                     : std::vector<std::string>{line};
    for (auto& part : parts) {
      std::string s = TrimAscii(part);
      while (!s.empty() && s.front() == '`')
        s.erase(s.begin());
      while (!s.empty() && s.back() == '`')
        s.pop_back();
      s = TrimAscii(s);
      if (!s.empty() &&
          std::find(lines.begin(), lines.end(), s) == lines.end()) {
        lines.push_back(s);
      }
    }
  }

  if (lines.empty()) {
    return draft.empty() ? raw : draft;
  }
  std::string joined;
  for (size_t i = 0; i < (std::min)(static_cast<size_t>(3), lines.size());
       ++i) {
    if (i > 0)
      joined.push_back('\n');
    joined += lines[i];
  }
  return joined;
}

void WeaselAiEngine::PipeServerLoop() {
  HANDLE h_req = CreatePermissivePipe(kPipeReqName, PIPE_ACCESS_INBOUND, 4096);
  HANDLE h_resp =
      CreatePermissivePipe(kPipeRespName, PIPE_ACCESS_OUTBOUND, 8192);

  while (running_.load()) {
    if (h_req == INVALID_HANDLE_VALUE || h_resp == INVALID_HANDLE_VALUE) {
      if (h_req != INVALID_HANDLE_VALUE)
        CloseHandle(h_req);
      if (h_resp != INVALID_HANDLE_VALUE)
        CloseHandle(h_resp);
      if (stop_event_ && WaitForSingleObject(stop_event_, 200) == WAIT_OBJECT_0)
        break;
      h_req = CreatePermissivePipe(kPipeReqName, PIPE_ACCESS_INBOUND, 4096);
      h_resp = CreatePermissivePipe(kPipeRespName, PIPE_ACCESS_OUTBOUND, 8192);
      continue;
    }

    if (!ConnectPipeInterruptible(h_req, stop_event_, 1000)) {
      continue;
    }

    std::string req_text = TrimAscii(PipeReadAll(h_req, stop_event_));
    DisconnectNamedPipe(h_req);
    CloseHandle(h_req);

    std::string reply;
    if (req_text == "__PING__") {
      reply = "PONG";
    } else if (req_text == "__FREE_VRAM__") {
      StopLlamaServer();
      reply = "FREED";
    } else {
      size_t t1 = req_text.find('\t');
      if (t1 != std::string::npos) {
        std::string mode = TrimAscii(req_text.substr(0, t1));
        size_t t2 = req_text.find('\t', t1 + 1);
        std::string raw = (t2 == std::string::npos)
                              ? TrimAscii(req_text.substr(t1 + 1))
                              : TrimAscii(req_text.substr(t1 + 1, t2 - t1 - 1));
        std::string draft =
            (t2 == std::string::npos) ? "" : TrimAscii(req_text.substr(t2 + 1));
        reply = QueryLlm(mode, raw, draft);
      } else if (!req_text.empty()) {
        reply = QueryLlm("@", req_text, "");
      }
    }

    HANDLE next_req =
        CreatePermissivePipe(kPipeReqName, PIPE_ACCESS_INBOUND, 4096);
    HANDLE next_resp =
        CreatePermissivePipe(kPipeRespName, PIPE_ACCESS_OUTBOUND, 8192);

    if (ConnectPipeInterruptible(h_resp, stop_event_, 2000)) {
      std::string payload = reply + "\n__END__\n";
      PipeWriteAll(h_resp, payload, stop_event_);
      Sleep(15);
      DisconnectNamedPipe(h_resp);
    }
    CloseHandle(h_resp);

    h_req = next_req;
    h_resp = next_resp;
  }

  if (h_req != INVALID_HANDLE_VALUE)
    CloseHandle(h_req);
  if (h_resp != INVALID_HANDLE_VALUE)
    CloseHandle(h_resp);
}
