import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs. WindowChrome on the real app window (Main.qml) in the demo: a
// press on the top edge moves the window only where no control is (the rail's ground, the
// headers' empty parts, the very edge), and a control under the press keeps it. Here the desktop
// draws the title bar, so the window buttons keep no room and the rail starts at its own padding.
Item {
    id: test
    readonly property bool busy: driver.busy

    onBusyChanged: if (!busy) {
        if (shell) shell.compose.quitting = true
        main.close()
    }
    Main { id: main; width: 1400; height: 860 }

    property var shell: null
    function find(item, predicate) {
        if (!item || !item.visible) return null
        if (predicate(item)) return item
        for (const child of item.children) {
            const result = find(child, predicate)
            if (result) return result
        }
        return null
    }
    function check(ok, what) {
        if (!ok) console.error("FAIL: " + what)
    }
    readonly property var chrome: find(main.contentItem, c => c.controlAt !== undefined && c.buttonsInset !== undefined)
    readonly property var rail: find(main.contentItem, c => c.buttonsRoom !== undefined)
    function centre(item) {
        return item.mapToItem(main.contentItem, item.width / 2, item.height / 2)
    }
    function button(within, label) {
        return find(within, c => c.clicked !== undefined && (c.text === label || c.Accessible.name === label))
    }

    StepDriver {
        id: driver
        windows: [main]
        steps: [
            { what: "the inbox opens its newest thread",
              until: () => (shell = shell ?? find(main.contentItem, c => c.listPane !== undefined && c.compose !== undefined)) !== null
                  && main.visible && shell.thread !== null,
              then: () => {
                  check(chrome !== null, "Main has its WindowChrome")
                  check(!chrome.active && chrome.buttonsInset === 0, "the desktop draws the title bar here: no buttons room")
                  check(rail.buttonsRoom === 0 && rail.topPadding === 10, "the rail starts at its own padding")

                  const list = shell.listPane
                  const controls = [
                      ["the rail's Mail button", find(rail, c => c.clicked !== undefined && c.current === true)],
                      ["Archive", button(shell.readerPane, qsTr("Archive"))],
                  ]
                  for (const [name, item] of controls) {
                      check(item !== null, name + " is on screen")
                      if (!item) continue
                      const at = centre(item)
                      check(chrome.controlAt(at.x, at.y), name + " keeps its press")
                  }
                  const listTop = list.mapToItem(main.contentItem, 0, 0)
                  const empty = [
                      ["the very top edge", main.width / 2, 1],
                      ["the rail's ground beside its buttons", 3, 30],
                      ["the list header's empty part", listTop.x + list.width / 2 + 40, 20],
                  ]
                  for (const [name, x, y] of empty)
                      check(!chrome.controlAt(x, y), name + " moves the window")
              } },
        ]
    }
}
