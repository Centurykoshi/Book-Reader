#include "native_auth.h"
#include <windows.h>
#include <wincred.h>
#include <shellapi.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <memory>
#include <string>
#include <optional>
#include <variant>

namespace {
const wchar_t kTarget[] = L"LumaBookReader.Native.Session.v1";
constexpr size_t kMax = 2048;
std::optional<std::string> Argument(const flutter::MethodCall<flutter::EncodableValue>& call,
                                    const char* key) {
  auto* args = call.arguments();
  if (!args) return {};
  auto* map = std::get_if<flutter::EncodableMap>(args);
  if (!map) return {};
  auto it = map->find(flutter::EncodableValue(key));
  if (it == map->end()) return {};
  if (auto value = std::get_if<std::string>(&it->second)) return *value;
  return {};
}
bool StrictUrl(const std::string& text) {
  static const std::string prefix = "https://bookwarmlight.vercel.app/api/native-auth/authorize?";
  if (text.size() > 2048 || text.rfind(prefix, 0) != 0) return false;
  for (unsigned char ch : text) {
    if (ch <= 32 || ch >= 127 || ch == '\\' || ch == '#') return false;
  }
  return text.size() > prefix.size();
}
std::wstring Wide(const std::string& input) {
  if (input.empty()) return {};
  auto size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, input.data(),
                                    static_cast<int>(input.size()), nullptr, 0);
  if (!size) return {};
  std::wstring result(static_cast<size_t>(size), L'\0');
  if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, input.data(),
                          static_cast<int>(input.size()), result.data(), size)) return {};
  return result;
}
}
void RegisterLumaNativeAuth(flutter::BinaryMessenger* messenger) {
  auto channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
    messenger, "art.luma.reader/nativeAuth", &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler(
    [](const auto& call, auto result) {
      if (call.method_name()=="openBrowser") {
        auto text=Argument(call,"url");
        if (!text || !StrictUrl(*text)) {
          result->Error("AUTH_DESTINATION", "Rejected native browser destination."); return;
        }
        auto url=Wide(*text);
        if (url.empty()) { result->Error("AUTH_DESTINATION","Invalid browser destination."); return; }
        auto instance=ShellExecuteW(nullptr,L"open",url.c_str(),nullptr,nullptr,SW_SHOWNORMAL);
        if (reinterpret_cast<INT_PTR>(instance)<=32) {
          result->Error("AUTH_BROWSER","Default browser unavailable."); return;
        }
        result->Success(); return;
      }
      if (call.method_name()=="vaultRead") {
        PCREDENTIALW found=nullptr;
        if (!CredReadW(kTarget,CRED_TYPE_GENERIC,0,&found)) {
          if (GetLastError()==ERROR_NOT_FOUND) result->Success();
          else result->Error("AUTH_VAULT","Windows credential vault unavailable.");
          return;
        }
        if (found->CredentialBlobSize==0 || found->CredentialBlobSize>kMax) {
          CredFree(found); result->Error("AUTH_VAULT","Invalid stored credential size."); return;
        }
        std::string value(reinterpret_cast<char*>(found->CredentialBlob),found->CredentialBlobSize);
        SecureZeroMemory(found->CredentialBlob,found->CredentialBlobSize);
        CredFree(found);
        result->Success(flutter::EncodableValue(value));
        SecureZeroMemory(value.data(),value.size());
        return;
      }
      if (call.method_name()=="vaultWrite") {
        auto value=Argument(call,"value");
        if (!value || value->empty() || value->size()>kMax || value->find('\0')!=std::string::npos) {
          result->Error("AUTH_VAULT", "Invalid credential size."); return;
        }
        CREDENTIALW entry={};
        entry.Type=CRED_TYPE_GENERIC;
        entry.TargetName=const_cast<wchar_t*>(kTarget);
        entry.CredentialBlobSize=static_cast<DWORD>(value->size());
        entry.CredentialBlob=reinterpret_cast<LPBYTE>(value->data());
        // This is local to the current Windows user's Credential Manager
        // (not CRED_PERSIST_ENTERPRISE/roaming, not machine-wide access).
        entry.Persist=CRED_PERSIST_LOCAL_MACHINE;
        entry.UserName=const_cast<wchar_t*>(L"Luma Book Reader session");
        const BOOL ok=CredWriteW(&entry,0);
        SecureZeroMemory(value->data(),value->size());
        if (ok) result->Success(); else result->Error("AUTH_VAULT","Could not store encrypted credential.");
        return;
      }
      if (call.method_name()=="vaultClear") {
        if (CredDeleteW(kTarget,CRED_TYPE_GENERIC,0) || GetLastError()==ERROR_NOT_FOUND) result->Success();
        else result->Error("AUTH_VAULT","Could not remove encrypted credential.");
        return;
      }
      result->NotImplemented();
    });
}
