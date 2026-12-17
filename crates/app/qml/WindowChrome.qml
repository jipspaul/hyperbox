import QtQuick
import Hyperbox

// The title bar's work, where the window's content runs under the system's title bar
// (Platform.contentUnderTitleBar, macOS): the room the window buttons keep at the top of the app
// rail, and the top edge that moves the window and answers a double click. Main puts it under the
// app, so it takes only the presses that no control takes. Where the desktop decorates the window,
// it does nothing.
Item {
    id: root

    // The window's content item: the controls under a press are found in it.
    required property Item content
    // The content runs under the title bar: Main sets the window's flags from it.
    property bool active: Platform.contentUnderTitleBar
    // The window buttons' room at the top of the window: their safe area. 0 where the desktop
    // draws the title bar, and in full screen, where macOS hides the buttons.
    readonly property real buttonsInset: active ? SafeArea.margins.top : 0

    // True when a control (a button, a field) is under the window point (x, y): its press stays
    // its own. Runs once per press, never per frame.
    function controlAt(x, y, item = content) {
        const kids = Array.from(item.children).filter(c => c.visible && c.opacity > 0 && c !== root)
        for (const child of kids.sort((a, b) => b.z - a.z)) {
            const inside = child.contains(child.mapFromItem(content, x, y))
            if (!inside && child.clip) continue
            if (inside && (child.clicked !== undefined || child.cursorPosition !== undefined)) return true
            if (controlAt(x, y, child)) return true
        }
        return false
    }

    anchors.fill: parent
    // The native title text follows the window's new flags, once Main has set them.
    onActiveChanged: Qt.callLater(() => Platform.titleBarChanged())

    // The top edge, down to the end of the headers' first row.
    Item {
        anchors { left: parent.left; right: parent.right; top: parent.top }
        height: 50
        enabled: root.active

        DragHandler {
            target: null
            onActiveChanged: {
                const at = centroid.pressPosition
                if (active && !root.controlAt(at.x, at.y)) root.Window.window.startSystemMove()
            }
        }
        TapHandler {
            onDoubleTapped: point => {
                if (root.controlAt(point.position.x, point.position.y)) return
                const window = root.Window.window
                const action = Platform.titleBarDoubleClick()
                if (action === "minimize") window.showMinimized()
                else if (action === "zoom") window.visibility === Window.Maximized ? window.showNormal() : window.showMaximized()
            }
        }
    }
}
