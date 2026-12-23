#pragma once

#include <windows.h>
#include <atomic>
#include <filesystem>
#include <mutex>
#include <string>
#include <thread>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

class WeaselAiEngine {
 public:
  WeaselAiEngine();
  ~WeaselAiEngine();

  void Start();
  void Stop();

  // Tray menu handlers
  void OpenOrCreateConfig();
  void LaunchModelDownloader();
  void FreeVramNow();
  void LaunchPersonalSft();

 private:
  struct AiConfig {
    bool enabled = true;
    std::string provider = "local";
    int port = 18964;
    int idle_timeout_sec = 180;
    int context_size = 512;
    int gpu_layers = 99;
    std::string device = "auto";
    std::vector<std::string> extra_terms;
    std::string api_base = "https://api.deepseek.com/v1";
    std::string api_key;
    std::string api_model = "deepseek-chat";
  };

  struct PersonalEntry {
    std::string mode;
    std::string raw;
    std::string src;
    std::string target;
    std::unordered_set<std::string> bigrams;
  };

  struct ConceptInfo {
    std::string domain;
    std::vector<std::string> hosts;
    std::string port;
    std::vector<std::string> tech_entities;
    std::vector<std::string> rule_candidates;
    std::string summary_tag;
  };

  void EnsureUserSetup();
  void ReloadConfigIfNeeded(bool force = false);
  void LoadVocabOnce();
  void ReloadPersonalMemoryIfNeeded();

  std::filesystem::path InstallDir() const;
  std::filesystem::path UserAiDir() const;
  std::filesystem::path SharedAiDir() const;
  std::filesystem::path FindLlamaServerExe() const;
  std::filesystem::path FindModelGguf() const;

  void PipeServerLoop();
  void IdleWatchdogLoop();

  bool EnsureLlamaStartedAsync();
  void StartLlamaWorker();
  void StopLlamaServer();
  bool IsLlamaHealthy(int port) const;

  std::string SegmentAlpha(const std::string& chunk) const;
  std::string SegmentPinyin(const std::string& raw) const;
  ConceptInfo ExtractConcepts(const std::string& mode,
                              const std::string& raw,
                              const std::string& segmented,
                              const std::string& draft);
  std::vector<std::pair<std::string, std::string>> BuildMessages(
      const std::string& mode,
      const std::string& raw,
      const std::string& draft,
      const ConceptInfo& concepts) const;
  std::string QueryLlm(const std::string& mode,
                       const std::string& raw,
                       const std::string& draft);
  bool CallChatCompletionHttp(
      const AiConfig& cfg,
      const std::vector<std::pair<std::string, std::string>>& messages,
      std::string* out_content,
      std::string* out_err) const;

  void LogLine(const std::string& msg) const;

  std::atomic<bool> running_{false};
  HANDLE stop_event_ = NULL;
  HANDLE singleton_mutex_ = NULL;
  std::thread pipe_thread_;
  std::thread watchdog_thread_;

  mutable std::mutex cfg_mutex_;
  AiConfig config_;
  std::filesystem::file_time_type cfg_mtime_{};
  bool vocab_loaded_ = false;
  std::unordered_set<std::string> valid_syllables_;
  std::unordered_set<std::string> english_words_;
  std::unordered_set<std::string> ssh_hosts_;
  std::unordered_set<std::string> tech_words_;

  std::mutex mem_mutex_;
  std::filesystem::file_time_type mem_mtime_{};
  std::vector<PersonalEntry> personal_entries_;

  std::mutex llama_mutex_;
  HANDLE llama_process_ = NULL;
  std::atomic<bool> llama_ready_{false};
  std::atomic<bool> llama_starting_{false};
  std::atomic<long long> last_used_epoch_{0};
};
