/* 常驻进程（Agent/agent.m）和应用（App/）共用的约定：偏好键、通知名、默认快捷键。
   两边各编各的，靠这一份保持一致。 */
#ifndef CAPTURE_SHARED_H
#define CAPTURE_SHARED_H

#define CA_IDENTIFIER "com.serenbuild.CaptureAnything"

/* 分布式通知 */
#define CA_NOTE_RELOAD "com.serenbuild.CaptureAnything.hotkeys.reload"
#define CA_NOTE_SUSPEND "com.serenbuild.CaptureAnything.hotkeys.suspend"
#define CA_NOTE_UPDATE "com.serenbuild.CaptureAnything.update"
#define CA_NOTE_LANGUAGE "com.serenbuild.CaptureAnything.language"

/* 偏好设置 */
#define CA_KEY_CHINESE "chinese"
#define CA_KEY_HOTKEY_PREFIX "hotkey."
#define CA_KEY_HOTKEY_FAILURES "hotkeyFailures"
#define CA_KEY_AVAILABLE_VERSION "availableVersion"
#define CA_KEY_AUTO_UPDATE "autoUpdate"
#define CA_KEY_LAST_CHECK "lastUpdateCheck"
#define CA_KEY_ONBOARDED "onboardingDone"

/* 默认快捷键都是 ⌥⌘ 加一个字母；键码即 kVK_ANSI_A 和 kVK_ANSI_E。 */
#define CA_CAPTURE_CODE 0
#define CA_CAPTURE_LETTER "a"
#define CA_LIBRARY_CODE 14
#define CA_LIBRARY_LETTER "e"
#endif
