#pragma once
// Qt's own quit (what Qt.quit() does): the Quit event closes the windows and ends the event loop,
// and main() does its last steps. The end of the quit flow on a system that has no quit of its
// own (`Platform::quit`).
void hyperbox_app_qt_quit();

class QQmlApplicationEngine;
// Ends the event loop with code 1 when a component of this engine fails to load (Main.qml). With
// no window the app could never quit, and it held the profile: the next start handed its launch
// to an app that showed nothing.
void hyperbox_app_exit_on_failed_load(QQmlApplicationEngine &engine);
