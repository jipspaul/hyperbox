import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs. The docked sidebar's handle on the real app window (Main.qml):
// a drag of the handle and its keys change the sidebar's width within its limits, the list moves
// with it, a narrow window shows no more than sidebar-width while keeping the choice, and the
// handle goes while the sidebar is closed.
Item {
    id: test
    readonly property bool busy: driver.busy
    property real listX
    property real mark

    onBusyChanged: if (!busy) {
        if (shell) shell.compose.quitting = true
        main.close()
    }
    Main { id: main }
    TestEvent { id: input }

    property var shell: null
    function findShell() {
        const loader = findAny(main.contentItem, c => c.item?.listPane !== undefined && c.item?.compose !== undefined)
        return loader ? loader.item : null
    }
    // Found once, in a step: a binding that walks the tree runs again on every change of it.
    property var resizer: null
    property var sidebar: null

    function check(ok, what) {
        if (!ok) console.error("FAIL: " + what)
    }
    function findAny(item, predicate) {
        if (!item) return null
        if (predicate(item)) return item
        for (const child of item.children) {
            const result = findAny(child, predicate)
            if (result) return result
        }
        return null
    }
    function key(value, modifiers = Qt.NoModifier) {
        main.requestActivate()
        input.keyClick(value, modifiers, -1)
    }
    // The sidebar's width on screen: its column in the shell's layout.
    function shown() { return resizer.parent.width }
    function listLeft() { return shell.listPane.mapToItem(shell, 0, 0).x }
    // A real drag of the handle by `dx` px, in steps, in window coordinates.
    function drag(dx) {
        const at = resizer.mapToItem(main.contentItem, resizer.width / 2, resizer.height / 2)
        input.mousePress(main.contentItem, at.x, at.y, Qt.LeftButton, Qt.NoModifier, -1)
        for (let i = 1; i <= 4; i++)
            input.mouseMove(main.contentItem, at.x + dx * i / 4, at.y, -1, Qt.LeftButton, Qt.NoModifier)
        input.mouseRelease(main.contentItem, at.x + dx, at.y, Qt.LeftButton, Qt.NoModifier, -1)
    }

    StepDriver {
        id: driver
        windows: [main]
        steps: [
            { what: "the inbox opens", until: () => (shell = shell ?? findShell()) !== null && main.visible && shell.nav.accounts.length,
              then: () => {
                  resizer = findAny(shell, c => c.objectName === "sidebarResizer")
                  sidebar = findAny(shell, c => c.mailboxActivated !== undefined && !c.fill)
                  check(resizer !== null && sidebar !== null, "the handle and the docked sidebar exist")
                  shell.sidebarExpanded = true
                  shell.sidebarWidth = Theme.sidebarWidth
                  main.width = 1600
              } },
            { what: "the sidebar docks at its default width", until: () => shell.docked && resizer?.visible && shown() === Theme.sidebarWidth,
              then: () => {
                  check(sidebar.width === Theme.sidebarWidth, "the sidebar is sidebar-width wide")
                  test.listX = listLeft()
                  drag(60)
              } },
            { what: "a drag widens the sidebar", until: () => shown() === Theme.sidebarWidth + 60,
              then: () => {
                  check(shell.sidebarWidth === Theme.sidebarWidth + 60, "the drag stores the width, got " + shell.sidebarWidth)
                  check(sidebar.width === shown(), "the sidebar fills its column, got " + sidebar.width)
                  check(Math.abs(listLeft() - test.listX - 60) <= 1, "the list moves with the sidebar")
                  drag(400)
              } },
            { what: "a long drag stops at sidebar-width-max", until: () => shown() === Theme.sidebarWidthMax,
              then: () => drag(-600) },
            { what: "a long drag the other way stops at sidebar-width-min", until: () => shown() === Theme.sidebarWidthMin,
              then: () => {
                  resizer.forceActiveFocus(Qt.TabFocusReason)
                  key(Qt.Key_Right)
              } },
            { what: "Right steps 16 px", until: () => shown() === Theme.sidebarWidthMin + 16,
              then: () => key(Qt.Key_End) },
            { what: "End goes to the widest", until: () => shown() === Theme.sidebarWidthMax,
              then: () => test.mark = Date.now() },
            // The handle stores the width on screen 50 ms after a change: let it settle first.
            { what: "the handle settles", until: () => Date.now() - test.mark > 200,
              then: () => {
                  check(resizer.Accessible.name === qsTr("Resize sidebar"), "the handle names the sidebar")
                  // Docked, with no room for more than sidebar-width beside the least list and reader.
                  main.width = Theme.widthExpanded + 20
              } },
            { what: "a narrow window shows sidebar-width and keeps the choice",
              until: () => shell.docked && shell.width === Theme.widthExpanded + 20 - Theme.railWidth && shown() === Theme.sidebarWidth,
              then: () => {
                  check(shell.sidebarWidth === Theme.sidebarWidthMax, "the stored width stays, got " + shell.sidebarWidth)
                  main.width = 1600
              } },
            { what: "a wide window shows the choice again", until: () => shown() === Theme.sidebarWidthMax,
              then: () => {
                  shell.listPane.listView.forceActiveFocus()
                  key(Qt.Key_L)
              } },
            { what: "L closes the sidebar and its handle", until: () => !shell.sidebarExpanded && !resizer.visible && shown() === 0,
              then: () => key(Qt.Key_L) },
            { what: "L opens it at the chosen width", until: () => shell.sidebarExpanded && resizer.visible && shown() === Theme.sidebarWidthMax,
              then: () => {
                  resizer.forceActiveFocus(Qt.TabFocusReason)
                  key(Qt.Key_Return)
              } },
            { what: "Enter resets to sidebar-width", until: () => shown() === Theme.sidebarWidth && shell.sidebarWidth === Theme.sidebarWidth },
        ]
    }
}
