#include "source_sessions.h"

#include <windows.h>
#include <dpapi.h>
#include <shlobj.h>

#include <string>
#include <utility>
#include <variant>
#include <vector>

namespace {

constexpr DWORD kMaxRecordSize = 65536;
constexpr DWORD kMaxEncryptedSize = 2 * kMaxRecordSize;

std::wstring SessionPath() {
  PWSTR local_app_data = nullptr;
  if (FAILED(SHGetKnownFolderPath(FOLDERID_LocalAppData, KF_FLAG_CREATE, nullptr,
                                  &local_app_data))) {
    return {};
  }
  std::wstring directory(local_app_data);
  CoTaskMemFree(local_app_data);
  directory += L"\\dev.hako.app";
  if (!CreateDirectoryW(directory.c_str(), nullptr) &&
      GetLastError() != ERROR_ALREADY_EXISTS) {
    return {};
  }
  return directory + L"\\source_sessions.v1";
}

bool ReadSession(const std::wstring& path, std::string& record) {
  const HANDLE file = CreateFileW(path.c_str(), GENERIC_READ,
                                 FILE_SHARE_READ | FILE_SHARE_DELETE, nullptr,
                                 OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) {
    return GetLastError() == ERROR_FILE_NOT_FOUND;
  }
  LARGE_INTEGER size;
  if (!GetFileSizeEx(file, &size) || size.QuadPart <= 0 ||
      size.QuadPart > static_cast<LONGLONG>(kMaxEncryptedSize)) {
    CloseHandle(file);
    return false;
  }
  const auto length = static_cast<DWORD>(size.QuadPart);
  std::vector<BYTE> encrypted(length);
  DWORD bytes_read = 0;
  const bool read = ReadFile(file, encrypted.data(), length, &bytes_read,
                             nullptr) && bytes_read == length;
  CloseHandle(file);
  if (!read) {
    return false;
  }
  DATA_BLOB input{length, encrypted.data()};
  DATA_BLOB output{};
  if (!CryptUnprotectData(&input, nullptr, nullptr, nullptr, nullptr,
                          CRYPTPROTECT_UI_FORBIDDEN, &output)) {
    return false;
  }
  const bool valid = output.cbData > 0 && output.cbData <= kMaxRecordSize;
  if (valid) {
    record.assign(reinterpret_cast<const char*>(output.pbData), output.cbData);
  }
  SecureZeroMemory(output.pbData, output.cbData);
  LocalFree(output.pbData);
  return valid;
}

bool WriteSession(const std::wstring& path, const std::string& record) {
  DATA_BLOB input{
      static_cast<DWORD>(record.size()),
      reinterpret_cast<BYTE*>(const_cast<char*>(record.data()))};
  DATA_BLOB output{};
  if (!CryptProtectData(&input, nullptr, nullptr, nullptr, nullptr,
                        CRYPTPROTECT_UI_FORBIDDEN, &output)) {
    return false;
  }
  const std::wstring temporary =
      path + L"." + std::to_wstring(GetCurrentProcessId()) + L".tmp";
  const HANDLE file = CreateFileW(temporary.c_str(), GENERIC_WRITE, 0, nullptr,
                                 CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  bool written = false;
  if (file != INVALID_HANDLE_VALUE) {
    DWORD bytes_written = 0;
    written = WriteFile(file, output.pbData, output.cbData, &bytes_written,
                        nullptr) && bytes_written == output.cbData &&
              FlushFileBuffers(file);
    CloseHandle(file);
  }
  LocalFree(output.pbData);
  if (written && MoveFileExW(temporary.c_str(), path.c_str(),
                            MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
    return true;
  }
  DeleteFileW(temporary.c_str());
  return false;
}

}  // namespace

void RegisterSourceSessions(
    flutter::MethodChannel<flutter::EncodableValue>& channel) {
  channel.SetMethodCallHandler(
      [](const auto& call, auto result) {
        if (call.method_name() != "read" && call.method_name() != "write") {
          result->NotImplemented();
          return;
        }
        const auto path = SessionPath();
        if (path.empty()) {
          result->Error("SESSION_STORAGE_UNAVAILABLE");
          return;
        }
        if (call.method_name() == "read") {
          std::string record;
          if (!ReadSession(path, record)) {
            result->Error("SESSION_STORAGE_UNAVAILABLE");
          } else if (record.empty()) {
            result->Success();
          } else {
            result->Success(flutter::EncodableValue(std::move(record)));
          }
          return;
        }
        const auto* value = call.arguments();
        const auto* record = value ? std::get_if<std::string>(value) : nullptr;
        if (!record || record->empty() || record->size() > kMaxRecordSize ||
            !WriteSession(path, *record)) {
          result->Error("SESSION_STORAGE_UNAVAILABLE");
          return;
        }
        result->Success();
      });
}
