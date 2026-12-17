import QtQuick
import Hyperbox.Ui
import "support"

// Run by crates/app/tests/qml.rs. A note inside a card (Banner `tint`): a send-failed-tint fill
// with no frame and no shadow, its lines balanced (the same number of lines as a plain banner of
// the same width, none as wide), an alert for screen readers that is heard once when it shows,
// again when it says something new or shows again, and not while it is hidden. A banner without
// the tint keeps its card, and is not announced by it.
Item {
    id: test
    width: 700
    height: 300
    readonly property bool busy: driver.busy

    function check(ok, what) {
        if (!ok) console.error("FAIL: " + what)
    }
    function find(item, pred) {
        if (!item) return null
        if (pred(item)) return item
        for (const child of item.children) {
            const found = find(child, pred)
            if (found) return found
        }
        return null
    }

    property var heard: []
    property var plainHeard: []
    Banner {
        id: tinted
        x: 20
        y: 20
        width: 600
        tint: true
        tone: "danger"
        text: "Gmail could not deliver to sara@example.com. Hyperbox kept the message in the Outbox."
        action: "Try again"
        secondaryAction: "Edit"
        onAnnounced: text => test.heard.push(text)
    }
    Banner {
        id: plain
        x: 20
        y: 120
        width: 600
        tone: "danger"
        text: "Gmail could not deliver to sara@example.com. Hyperbox kept the message in the Outbox."
        action: "Try again"
        secondaryAction: "Edit"
        onAnnounced: text => test.plainHeard.push(text)
    }

    StepDriver {
        id: driver
        steps: [
            { what: "a tint is heard once when it shows", until: () => test.heard.length > 0, then: () => {
                  check(test.heard.length === 1 && test.heard[0].startsWith("Gmail could not deliver"), "heard once: " + test.heard)
                  check(tinted.Accessible.role === Accessible.AlertMessage, "an alert")
                  check(test.find(tinted.background, i => i instanceof BoxShadow) === null, "no shadow")
                  check(Qt.colorEqual(tinted.background.color, Theme.sendFailedTint), "the send-failed tint")
                  check(test.find(plain.background, i => i instanceof BoxShadow) !== null
                        && Qt.colorEqual(plain.background.color, Theme.surfaceCard), "a banner without the tint keeps its card")
                  check(test.plainHeard.length === 0, "a banner without the tint is not announced by it")
                  const mine = test.find(tinted, i => i.objectName === "text"), theirs = test.find(plain, i => i.objectName === "text")
                  check(mine.width === theirs.width, "the same room for the text: " + mine.width + ", " + theirs.width)
                  check(mine.lineCount === 2 && theirs.lineCount === 2, "two lines each: " + mine.lineCount + ", " + theirs.lineCount)
                  check(mine.contentWidth < theirs.contentWidth - 40,
                        "balanced lines, narrower than the plain banner's first line: " + mine.contentWidth + " / " + theirs.contentWidth)
                  tinted.text = tinted.text
                  tinted.text = "Gmail signed you out. Sign in and Hyperbox sends it."
              } },
            { what: "something new is heard", then: () => {
                  check(test.heard.length === 2 && test.heard[1].startsWith("Gmail signed you out"), "heard the new text once: " + test.heard)
                  tinted.shown = false
              } },
            { what: "hidden: nothing", until: () => !tinted.visible, then: () => {
                  check(test.heard.length === 2, "nothing while hidden")
                  tinted.shown = true
              } },
            { what: "shown again: heard again", then: () => check(test.heard.length === 3, "heard when it shows again: " + test.heard) },
        ]
    }
}
