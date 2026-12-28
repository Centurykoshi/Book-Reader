#include "window_chrome.h"

#include <dwmapi.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <cstdint>
#include <memory>
#include <optional>
#include <variant>

namespace {
// Numeric values documented for Windows 11 build 22000; older OS/SDK builds
// can reject them gracefully. The standard Win32 non-client frame is retained.
constexpr DWORD kDarkMode = 20;
constexpr DWORD kCaptionColor = 35;
constexpr DWORD kTextColor = 36;
constexpr COLORREF kSystemColor = 0xffffffff;
struct Colors {
  COLORREF caption;
  COLORREF text;
};
HWND active_window = nullptr;
std::optional<Colors> active_colors;
bool applying = false;

bool HighContrast() {
  HIGHCONTRASTW setting{};
  setting.cbSize = sizeof(setting);
  // Failure is treated conservatively as system accessibility mode.
  return !SystemParametersInfoW(SPI_GETHIGHCONTRAST, sizeof(setting), &setting, 0) ||
      (setting.dwFlags & HCF_HIGHCONTRASTON) != 0;
}

void DefaultColors(HWND window) {
  const COLORREF color = kSystemColor;
  DwmSetWindowAttribute(window, kCaptionColor, &color, sizeof(color));
  DwmSetWindowAttribute(window, kTextColor, &color, sizeof(color));
}

bool Apply(HWND window, const Colors& colors) {
  if (applying || !IsWindow(window)) return false;
  struct ApplyingGuard {
    ApplyingGuard() { applying = true; }
    ~ApplyingGuard() { applying = false; }
  } guard;
  if (HighContrast()) {
    DefaultColors(window);
    // Honor the system's own frame mode when accessibility is enabled.
    const BOOL honor_system = TRUE;
    DwmSetWindowAttribute(window, kDarkMode, &honor_system, sizeof(honor_system));
    return false;
  }
  // Match OS caption button light/dark behavior to the readable text choice.
  const BOOL dark = colors.text == RGB(255, 255, 255);
  DwmSetWindowAttribute(window, kDarkMode, &dark, sizeof(dark));
  const HRESULT caption = DwmSetWindowAttribute(
      window, kCaptionColor, &colors.caption, sizeof(colors.caption));
  const HRESULT text = DwmSetWindowAttribute(
      window, kTextColor, &colors.text, sizeof(colors.text));
  if (FAILED(caption) || FAILED(text)) {
    // Never leave an unreadable half-applied palette. Older Windows continues
    // using its normal frame (with dark-mode hint if the OS supports it).
    DefaultColors(window);
    return false;
  }
  return true;
}

std::optional<uint32_t> ColorArgument(const flutter::EncodableMap& args,
                                      const char* key) {
  const auto it = args.find(flutter::EncodableValue(key));
  if (it == args.end()) return {};
  int64_t value = -1;
  if (const auto* v = std::get_if<int32_t>(&it->second)) value = *v;
  else if (const auto* v64 = std::get_if<int64_t>(&it->second)) value = *v64;
  if (value < 0 || value > 0xffffff) return {};
  return static_cast<uint32_t>(value);
}

COLORREF Rgb(uint32_t rgb) {
  return RGB((rgb >> 16) & 255, (rgb >> 8) & 255, rgb & 255);
}
}  // namespace

void RegisterLumaWindowChrome(flutter::BinaryMessenger* messenger, HWND window) {
  active_window = window;
  active_colors.reset();
  auto channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "art.luma.reader/windowChrome",
      &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler([window](const auto& call, auto result) {
    if (call.method_name() != "applyCaption") {
      result->NotImplemented();
      return;
    }
    if (window != active_window || !IsWindow(window)) {
      result->Success(flutter::EncodableValue(false));
      return;
    }
    const auto* args = call.arguments()
        ? std::get_if<flutter::EncodableMap>(call.arguments()) : nullptr;
    const auto caption = args ? ColorArgument(*args, "caption") : std::nullopt;
    const auto text = args ? ColorArgument(*args, "text") : std::nullopt;
    if (!caption || !text || (*text != 0 && *text != 0xffffff)) {
      result->Error("WINDOW_CHROME", "Invalid caption palette.");
      return;
    }
    active_colors = Colors{Rgb(*caption), Rgb(*text)};
    const bool applied = Apply(window, *active_colors);
    result->Success(flutter::EncodableValue(applied));
  });
}

void RefreshLumaWindowChrome(HWND window) {
  if (window == active_window && active_colors) {
    Apply(window, *active_colors);
  }
}

void ForgetLumaWindowChrome(HWND window) {
  if (window == active_window) {
    active_window = nullptr;
    active_colors.reset();
  }
}
