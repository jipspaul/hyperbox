import QtQuick
import Hyperbox
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs. The outgoing cards take their places by the time each left,
// whatever order the tracker lists them in: a send that left its countdown later than the next
// one comes after it, and each one comes after the messages older than it.
Item {
    id: test
    readonly property bool busy: driver.busy
    function check(ok, what) { if (!ok) console.error("FAIL: " + what) }

    MessageStack { id: stack }

    StepDriver {
        id: driver
        steps: [
            { what: "two sends that left in the other order", then: () => {
                  // The dates the stack reads, with no cards made for them.
                  stack.byId = { 1: { id: 1, date: 100 }, 2: { id: 2, date: 400 } }
                  stack.outgoing = [{ kind: "outgoing", key: "o5", messageId: -6, at: 300000 },
                                    { kind: "outgoing", key: "o4", messageId: -5, at: 200000 }]
                  const items = stack.withOutgoing([{ kind: "message", key: "m1", messageId: 1 },
                                                    { kind: "message", key: "m2", messageId: 2 }])
                  const keys = items.map(item => item.key).join()
                  test.check(keys === "m1,o4,o5,m2", "the cards in the order they left, got " + keys)
              } }
        ]
    }
}
