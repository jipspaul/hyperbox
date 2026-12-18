import QtQuick
import Hyperbox
import "../../../ui/tests/support"

Item {
    id: test
    width: 1100
    height: 900
    readonly property bool busy: driver.busy
    AppShell { id: shell; anchors.fill: parent; frameWidth: test.width }
    function check(ok, text) { if (!ok) console.error("FAIL: " + text) }
    StepDriver {
        id: driver
        timeout: 15000
        steps: [
            { what: "accounts ready", until: () => shell.accounts.length >= 2 && shell.nav.accounts.length >= 2,
              then: () => {
                  shell.go(shell.accounts[0].id, "inbox", "")
                  shell.listOptions.setFilter("unread", true)
                  shell.go(shell.accounts[0].id, "folder", "Travel")
                  shell.listPane.search.text = "old query"
                  shell.applySearch()
                  check(shell.showSubscriptionMail(shell.accounts[0].id, "news@example.org"), "open sender")
              } },
            { what: "account sender search", until: () => shell.threads.searching && shell.scope === shell.accounts[0].id
                    && shell.query === 'from:"news@example.org"',
              then: () => {
                  check(shell.mailbox === "inbox" && shell.folder === "", "folder scope cleared")
                  check(shell.listOptions.only.length === 0, "saved unread filter suspended")
                  check(shell.showSubscriptionMail(shell.accounts[1].id, "news@example.org"), "same sender on second account")
              } },
            { what: "same sender uses second account", until: () => shell.scope === shell.accounts[1].id
                    && shell.threads.searching && shell.query === 'from:"news@example.org"',
              then: () => {
                  check(!shell.showSubscriptionMail(-999, "news@example.org"), "removed account refused")
                  check(!shell.showSubscriptionMail(shell.accounts[0].id, 'x" is:unread'), "injected sender refused")
                  check(shell.scope === shell.accounts[1].id && shell.query === 'from:"news@example.org"', "invalid request preserves search")
                  shell.listPane.search.clearQuery()
              } },
            { what: "clear returns to mail", until: () => !shell.threads.searching && shell.query === "",
              then: () => {
                  shell.go(shell.accounts[0].id, "inbox", "")
                  check(shell.listOptions.only.includes("unread"), "saved mailbox filter restored")
                  shell.listOptions.showAll()
                  check(shell.showSubscriptionMail(shell.accounts[0].id, "no-such-sender@example.invalid"), "remembered empty list opens")
              } },
            { what: "empty search", until: () => shell.threads.searching && shell.threads.threadCount === 0
                    && shell.query === 'from:"no-such-sender@example.invalid"',
              then: () => shell.listPane.search.clearQuery() },
            { what: "empty search clears", until: () => !shell.threads.searching && shell.query === "",
              then: () => shell.listPane.listView.forceActiveFocus() }
        ]
    }
}
