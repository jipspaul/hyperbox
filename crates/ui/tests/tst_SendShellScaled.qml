// env: QSG_USE_SIMPLE_ANIMATION_DRIVER=1
// env: HYPERBOX_CAPTURE_SCALE=1.6
import QtQuick

// tst_SendShell at a desktop scale of 1.6: the shell's quad and its contents sit on whole device
// pixels, so its start equals its source and its end equals the Surface there too.
Loader {
    readonly property bool busy: status !== Loader.Ready || item.busy
    source: "tst_SendShell.qml"
}
