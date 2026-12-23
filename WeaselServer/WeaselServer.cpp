// WeaselServer.cpp : main source file for WeaselServer.exe
//
//	WTL MessageLoop 封装了消息循环. 实现了 getmessage/dispatchmessage....

#include "stdafx.h"
#include "resource.h"
#include "WeaselService.h"
#include <WeaselIPC.h>
#include <WeaselUI.h>
#include <RimeWithWeasel.h>
#include <WeaselUtility.h>
#include <winsparkle.h>
#include <functional>
#include <ShellScalingApi.h>
#include <WinUser.h>
#include <tlhelp32.h>
#include <memory>
#include <vector>
#include <atlstr.h>
#pragma comment(lib, "Shcore.lib")
CAppModule _Module;

int WINAPI _tWinMain(HINSTANCE hInstance,
                     HINSTANCE /*hPrevInstance*/,
                     LPTSTR lpstrCmdLine,
                     int nCmdShow) {
  LoadWeaselLogLevelFromRegistry();
  LANGID langId = get_language_id();
  SetThreadUILanguage(langId);
  SetThreadLocale(langId);

  if (!IsWindowsBlueOrLaterEx()) {
    CString info, cap;
    info.LoadStringW(IDS_STR_SYSTEM_VERSION_WARNING);
    cap.LoadStringW(IDS_STR_SYSTEM_VERSION_WARNING_CAPTION);
    MessageBoxExW(NULL, info, cap, MB_ICONERROR, langId);
    return 0;
  }
  SetProcessDpiAwareness(PROCESS_PER_MONITOR_DPI_AWARE);

  // 防止服务进程开启输入法
  ImmDisableIME(-1);

  WCHAR user_name[20] = {0};
  DWORD size = _countof(user_name);
  GetUserName(user_name, &size);
  if (!_wcsicmp(user_name, L"SYSTEM")) {
    return 1;
  }

  HRESULT hRes = ::CoInitialize(NULL);
  // If you are running on NT 4.0 or higher you can use the following call
  // instead to make the EXE free threaded. This means that calls come in on a
  // random RPC thread.
  // HRESULT hRes = ::CoInitializeEx(NULL, COINIT_MULTITHREADED);
  ATLASSERT(SUCCEEDED(hRes));

  // this resolves ATL window thunking problem when Microsoft Layer for Unicode
  // (MSLU) is used
  ::DefWindowProc(NULL, 0, 0, 0L);

  AtlInitCommonControls(
      ICC_BAR_CLASSES);  // add flags to support other controls

  hRes = _Module.Init(NULL, hInstance);
  ATLASSERT(SUCCEEDED(hRes));

  if (!wcscmp(L"/userdir", lpstrCmdLine)) {
    CreateDirectory(WeaselUserDataPath().c_str(), NULL);
    WeaselServerApp::explore(WeaselUserDataPath());
    return 0;
  }
  if (!wcscmp(L"/weaseldir", lpstrCmdLine)) {
    WeaselServerApp::explore(WeaselServerApp::install_dir());
    return 0;
  }
  if (!wcscmp(L"/ascii", lpstrCmdLine) || !wcscmp(L"/nascii", lpstrCmdLine)) {
    weasel::Client client;
    bool ascii = !wcscmp(L"/ascii", lpstrCmdLine);
    if (client.Connect())  // try to connect to running server
    {
      if (ascii)
        client.TrayCommand(ID_WEASELTRAY_ENABLE_ASCII);
      else
        client.TrayCommand(ID_WEASELTRAY_DISABLE_ASCII);
    }
    return 0;
  }
  if (!wcscmp(L"/ai-download", lpstrCmdLine) ||
      !wcscmp(L"/ai-config", lpstrCmdLine) ||
      !wcscmp(L"/ai-free", lpstrCmdLine) || !wcscmp(L"/ai-sft", lpstrCmdLine)) {
    weasel::Client client;
    if (client.Connect()) {
      if (!wcscmp(L"/ai-download", lpstrCmdLine))
        client.TrayCommand(ID_WEASELTRAY_AI_DOWNLOAD_MODEL);
      else if (!wcscmp(L"/ai-config", lpstrCmdLine))
        client.TrayCommand(ID_WEASELTRAY_AI_CONFIG);
      else if (!wcscmp(L"/ai-free", lpstrCmdLine))
        client.TrayCommand(ID_WEASELTRAY_AI_FREE_VRAM);
      else if (!wcscmp(L"/ai-sft", lpstrCmdLine))
        client.TrayCommand(ID_WEASELTRAY_AI_RUN_SFT);
    }
    return 0;
  }

  // command line option /q stops the running server
  bool quit = !wcscmp(L"/q", lpstrCmdLine) || !wcscmp(L"/quit", lpstrCmdLine);
  // restart or stop if already running (including an instance still
  // initializing)
  {
    const DWORD self_pid = GetCurrentProcessId();
    auto find_other_server_pids = [self_pid]() -> std::vector<DWORD> {
      std::vector<DWORD> pids;
      HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
      if (snap == INVALID_HANDLE_VALUE)
        return pids;
      PROCESSENTRY32W pe{};
      pe.dwSize = sizeof(pe);
      if (Process32FirstW(snap, &pe)) {
        do {
          if (pe.th32ProcessID != self_pid &&
              !_wcsicmp(pe.szExeFile, L"WeaselServer.exe")) {
            pids.push_back(pe.th32ProcessID);
          }
        } while (Process32NextW(snap, &pe));
      }
      CloseHandle(snap);
      return pids;
    };

    weasel::Client client;
    for (int attempt = 0; attempt < 40; ++attempt) {
      if (client.Connect()) {
        client.ShutdownServer();
      } else {
        HWND ipc_wnd = FindWindowW(NULL, WEASEL_IPC_WINDOW);
        if (ipc_wnd)
          PostMessageW(ipc_wnd, WM_CLOSE, 0, 0);
      }
      if (find_other_server_pids().empty())
        break;
      Sleep(75);
    }

    if (quit) {
      for (DWORD pid : find_other_server_pids()) {
        HANDLE hp = OpenProcess(PROCESS_TERMINATE | SYNCHRONIZE, FALSE, pid);
        if (hp) {
          TerminateProcess(hp, 0);
          WaitForSingleObject(hp, 1500);
          CloseHandle(hp);
        }
      }
      return 0;
    }
  }

  bool check_updates = !wcscmp(L"/update", lpstrCmdLine);
  if (check_updates) {
    WeaselServerApp::check_update();
  }

  CreateDirectory(WeaselUserDataPath().c_str(), NULL);

  int nRet = 0;
  try {
    LOG(INFO) << "constructing WeaselServerApp";
    WeaselServerApp app;
    RegisterApplicationRestart(NULL, 0);
    LOG(INFO) << "starting WeaselServerApp";
    nRet = app.Run();
    LOG(INFO) << "WeaselServerApp::Run returned: " << nRet;
  } catch (DWORD error) {
    LOG(ERROR) << "WeaselServer failed with Win32 error: " << error;
    nRet = -1;
  } catch (const std::exception& ex) {
    LOG(ERROR) << "WeaselServer failed with exception: " << ex.what();
    nRet = -1;
  } catch (...) {
    LOG(ERROR) << "WeaselServer failed with unknown exception";
    nRet = -1;
  }

  _Module.Term();
  ::CoUninitialize();

  return nRet;
}
