import QtQuick
import QtTest
import Hyperbox
import "../../../ui/tests/support"

Item {
    id: test
    width: 1440
    height: 900
    readonly property bool busy: driver.busy
    property real selectedThread: -1
    TestEvent { id: input }
    AppShell { id: shell; anchors.fill: parent; frameWidth: test.width }
    function check(ok, text) { if (!ok) console.error("FAIL: " + text) }
    function find(item, name) {
        if (!item || !item.visible) return null
        if (item.objectName === name) return item
        for (const child of item.children) {
            const result = find(child, name)
            if (result) return result
        }
        return null
    }
    StepDriver {
        id: driver
        timeout: 15000
        steps: [
            { what: "mail and subscription registry ready", until: () => shell.thread !== null && Subscriptions.ready,
              then: () => {
                  selectedThread = shell.currentThread
                  const address = shell.thread.messages[0].sender.email
                  shell.threads.setSubscriptionSenders(JSON.stringify([{ account: shell.thread.account.id, sender: address }]))
                  shell.listOptions.toggle()
              } },
            { what: "subscription filter in view options", until: () => shell.listOptions.popover.opened,
              then: () => {
                  const button = find(shell.listOptions.popover.contentItem, "onlySubscriptions")
                  check(button && button.enabled, "subscription filter is available")
                  if (button) input.mouseClick(button, button.width / 2, button.height / 2, Qt.LeftButton, Qt.NoModifier, -1)
              } },
            { what: "matching subscription mail", until: () => shell.listOptions.only.includes("subscriptions")
                    && shell.threads.threadCount > 0 && shell.threads.rowOf(selectedThread) >= 0,
              then: () => {
                  check(shell.listOptions.chips.some(c => c.name === "subscriptions"), "removable subscription chip is visible")
                  shell.threads.setSubscriptionSenders("[]")
              } },
            { what: "empty saved list gives no matches", until: () => shell.threads.shownCount === 0,
              then: () => {
                  shell.listOptions.setFilter("subscriptions", false)
                  shell.listOptions.popover.close()
              } },
            { what: "removing filter restores mail", until: () => shell.threads.threadCount > 0
                    && !shell.listOptions.only.includes("subscriptions") && !shell.listOptions.popover.visible }
        ]
    }
}
