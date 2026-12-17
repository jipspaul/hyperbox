#pragma once
#include <cstdint>
#include "rust/cxx.h"
class QQmlApplicationEngine;
class QString;
// The notification-area icon (Windows): the white or black glyph (the taskbar's own theme), its
// tooltip, and a menu with Open, New message and Quit. A click on the icon is the Toggle choice.
// `action` gets the choice's tag (platform/windows/tray.rs). The icon comes back when Explorer
// starts again. Returns whether the icon shows.
bool hyperbox_app_tray_start(const QString &open, const QString &compose, const QString &quit,
                             rust::Fn<void(std::uint8_t)> action);
// The glyph (a white PNG) and the tooltip.
void hyperbox_app_tray_show(rust::Slice<const std::uint8_t> glyph, const QString &tip);
// The main window's taskbar button: the window this engine loaded.
void hyperbox_app_taskbar_follow(QQmlApplicationEngine &engine);
// The new-mail count on the main window's taskbar button (an overlay icon); 0 removes it.
// `label` is its spoken text.
void hyperbox_app_taskbar_badge(std::uint32_t count, const QString &label);
