import QtQuick
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// The platform pointer enters an Undo toast shortly before its deadline. The send's record holds
// the engine's undo window (the row's held rest) while the toast is held, beyond that deadline;
// on leave the engine's deadline moves on by the rest that was held.
Item {
    id: test
    readonly property bool busy: driver.busy
    // The host's own limit: the toast counts down its whole window first (the setting and the fold).
    readonly property int timeout: 25000
    property double heldAt
    property double releasedAt
    property real progress
    property real outbox: -1
    property real held: -1
    property int seconds: -1

    AppShell { id: shell; anchors.fill: parent }
    readonly property var flow: shell.compose
    readonly property var toast: flow.toast
    readonly property var sends: flow.sends
    function row(id) { return JSON.parse(Composer.outboxJson).find(r => r.id === id) ?? null }

    StepDriver {
        id: driver
        interval: 30
        timeout: 15000
        steps: [
            { what: "the accounts load", until: () => test.flow.accounts.length > 0,
              then: () => test.flow.send({ key: 1, kind: "new", account: test.flow.accounts[0].id,
                  message: -1, recipients: [{name: "Lina", email: "lina@example.com", field: "to", invalid: false}],
                  subject: "Hover before sending", text: "Hello Lina." }) },
            { what: "the toast nears its deadline", until: () => test.toast.opened && test.toast.remaining < 0.22,
              then: () => {
                  const item = test.toast.contentItem
                  const position = item.mapToItem(null, item.width / 2, item.height / 2)
                  WheelInput.movePointer(position.x, position.y)
              } },
            { what: "the hover holds the message, and the engine its window",
              until: () => test.toast.paused && test.flow.heldOutbox >= 0 && test.row(test.flow.heldOutbox)?.heldMs > 0,
              then: () => {
                  test.outbox = test.flow.heldOutbox
                  const record = test.sends.recordOf(test.outbox)
                  if (!record.held || record.phase !== "pending")
                      throw new Error("The record is not held: " + JSON.stringify([record.held, record.phase]))
                  test.held = test.row(test.outbox).heldMs
                  test.seconds = test.sends.secondsLeft(record)
                  test.progress = test.toast.remaining
                  test.heldAt = Date.now()
              } },
            { what: "the hover lasts past the deadline", until: () => Date.now() - test.heldAt >= 3100,
              then: () => {
                  if (test.flow.waiting !== 1 || !test.toast.visible || Math.abs(test.progress - test.toast.remaining) > 0.01)
                      throw new Error("The message or countdown advanced during hover")
                  const record = test.sends.recordOf(test.outbox)
                  if (test.row(test.outbox)?.heldMs !== test.held || test.sends.secondsLeft(record) !== test.seconds || record.phase !== "pending")
                      throw new Error("The engine's window moved during hover: " + JSON.stringify(test.row(test.outbox)))
                  WheelInput.movePointer(5, 5)
                  test.releasedAt = Date.now()
              } },
            { what: "the release resumes the window from the rest it held", until: () => test.row(test.outbox)?.heldMs === null,
              then: () => {
                  const deadline = test.row(test.outbox).sendAtMs
                  if (Math.abs(deadline - (test.releasedAt + test.held)) > 500 || test.flow.heldOutbox >= 0)
                      throw new Error("The deadline after the release is " + (deadline - test.releasedAt) + " ms away, held " + test.held)
              } },
            { what: "the message is sent", until: () => test.flow.waiting === 0,
              then: () => {
                  if (test.flow.heldOutbox >= 0 || Date.now() - test.releasedAt < 800)
                      throw new Error("Leaving the toast skipped the remaining undo time")
              } },
        ]
    }
}
