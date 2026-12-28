#pragma once

#include <windows.h>
#include <flutter/binary_messenger.h>

// Native non-client attributes only. Never modifies system-wide settings.
void RegisterLumaWindowChrome(flutter::BinaryMessenger* messenger, HWND window);
void RefreshLumaWindowChrome(HWND window);
void ForgetLumaWindowChrome(HWND window);
