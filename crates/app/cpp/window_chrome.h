#pragma once

#include <QtQml/QQmlApplicationEngine>

// Keeps the main window, and hides its title text while its content runs under the title bar
// (Qt::ExpandedClientAreaHint): the title bar then shows only its buttons.
void hyperbox_app_follow_title_bar(QQmlApplicationEngine &engine);
// Shows or hides the main window's title text again, after its flags changed.
void hyperbox_app_apply_title_bar();

// What a double click on the title bar does, from System Settings › Desktop & Dock:
// 0 nothing, 1 zoom, 2 minimize.
int hyperbox_app_title_bar_double_click();
