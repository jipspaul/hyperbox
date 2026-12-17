import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui

// Capture driver for images a reply quotes by `cid:`: the demo's "Venue photos" thread (in Gmail's
// Travel folder). Lina's reply quotes Karim's photo without sending it again, so the reader finds
// it in Karim's mail, and names a floor plan no mail has, which draws a quiet box. Saves
// <out>-folded.png and <out>-open.png (the quote opened by a click on its summary):
//   hyperbox-capture file://$PWD/crates/app/tests/capture/QuotedImages.qml /tmp/qi/dark.png 1280 900 dark
Item {
    id: test
    property bool busy: true
    width: 1280
    height: 900
    TestEvent { id: input }

    readonly property string out: Qt.application.arguments.filter(a => !a.startsWith("-qmljsdebugger="))[2]
    readonly property string base: out.replace(/\.png$/, "")
    readonly property string subject: "Venue photos"

    AppShell { id: shell; anchors.fill: parent }

    function find(item, match) {
        if (!item) return null
        if (match(item)) return item
        for (const child of item.children) {
            const found = find(child, match)
            if (found) return found
        }
        return null
    }
    // The open page that holds the quote fold.
    function quotePage() {
        return find(test, i => i.toString().startsWith("MailPage") && i.visible && i.probe("quoted text").text !== undefined)
    }
    function row() {
        for (let i = 0; i < shell.threads.threadCount; i++)
            if (shell.threads.data(shell.threads.index(i, 0), 0x0100 + 2) === subject) return i
        return -1
    }
    property int pending: 0
    function save(name) {
        pending++
        test.Window.window.contentItem.grabToImage(result => {
            result.saveToFile(base + "-" + name + ".png")
            pending--
        })
    }

    property int step: 0
    property var steps: [
        { ready: () => shell.threads.threadCount === 16, run: () => shell.go(shell.nav.accounts[0].id, "", "Travel") },
        { ready: () => row() >= 0, run: () => shell.listPane.listView.currentIndex = row() },
        { ready: () => shell.thread?.subject === test.subject && quotePage() !== null, wait: 800, run: () => save("folded") },
        { run: () => {
            const page = quotePage(), summary = page.probe("quoted text")
            input.mouseClick(page, summary.x + summary.width / 2, summary.y + summary.height / 2, Qt.LeftButton, Qt.NoModifier, -1)
        } },
        { wait: 2500, run: () => save("open") },
    ]
    Timer {
        interval: 16
        repeat: true
        running: true
        property real since: 0
        onTriggered: {
            const s = test.steps[test.step]
            if (!s) {
                if (test.pending === 0) { running = false; test.busy = false }
                return
            }
            if (s.ready && !s.ready()) { since = 0; return }
            if (since === 0) since = Date.now()
            if (Date.now() - since < (s.wait ?? 0)) return
            since = 0
            test.step++
            s.run?.()
        }
    }
}
