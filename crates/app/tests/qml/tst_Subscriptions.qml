import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

Item {
    id: test
    width: 1100
    height: 900
    readonly property bool busy: driver.busy
    property int opened: 0
    property int drafts: 0
    property string draftAddress: ""
    InlineReply { id: inline; visible: false }
    Toast { id: notice; parent: test }
    ComposeFlow {
        id: flow
        anchors.fill: parent
        window: null
        replyEditor: inline
        toast: notice
        outbox: []
    }
    QtObject {
        id: fake
        property string rowsJson: "[]"
        property string status: ""
        property bool busy: false
        property bool ready: true
        property int scans: 0
        function scan(restart) { scans++; busy = true }
        function cancel() { busy = false; status = "Scan stopped." }
    }
    SubscriptionsPage {
        id: page
        anchors.fill: parent
        backend: fake
        openUrl: url => { test.opened++; return true }
        onEmailRequested: (link, address) => {
            test.drafts++
            test.draftAddress = address
            test.check(link.startsWith("mailto:"), "email action uses a mailto")
        }
    }
    function check(ok, text) { if (!ok) console.error("FAIL: " + text) }
    StepDriver {
        id: driver
        timeout: 10000
        steps: [
            { what: "demo accounts ready", until: () => page.accounts.length > 0,
              then: () => {
                  const a = page.accounts[0]
                  fake.rowsJson = JSON.stringify([{account:a.id, address:a.address, identity:"news.example.org",
                      sender:"news@example.org", last_seen:1800000000, website:"https://example.org/out",
                      email:"mailto:leave@example.org?subject=Unsubscribe"}])
                  test.check(test.opened === 0 && test.drafts === 0, "discovery never opens destinations")
                  page.askScan(false)
              } },
            { what: "scan confirmation", until: () => page.scanDialog.opened,
              then: () => {
                  test.check(page.busy && fake.scans === 0, "scan waits for consent")
                  page.scanDialog.reject()
              } },
            { what: "canceled scan", until: () => !page.scanDialog.visible,
              then: () => {
                  test.check(fake.scans === 0, "cancel has no scan side effect")
                  page.askScan(false)
              } },
            { what: "accept scan", until: () => page.scanDialog.opened,
              then: () => page.scanDialog.confirm() },
            { what: "scan started", until: () => fake.busy && !page.scanDialog.visible,
              then: () => {
                  test.check(fake.scans === 1, "scan starts once")
                  fake.cancel()
                  page.search.text = "missing"
              } },
            { what: "filter empty", until: () => page.filtered.length === 0,
              then: () => page.search.text = "news" },
            { what: "list found", until: () => page.filtered.length === 1,
              then: () => page.askAction(page.filtered[0], true) },
            { what: "website confirmation", until: () => page.actionDialog.opened,
              then: () => {
                  test.check(test.opened === 0, "website waits for consent")
                  page.actionDialog.reject()
              } },
            { what: "website canceled", until: () => !page.actionDialog.visible,
              then: () => {
                  test.check(test.opened === 0, "cancel does not open website")
                  page.askAction(page.filtered[0], true)
              } },
            { what: "website accepted", until: () => page.actionDialog.opened,
              then: () => page.actionDialog.confirm() },
            { what: "manual website", until: () => test.opened === 1 && !page.actionDialog.visible,
              then: () => page.askAction(page.filtered[0], false) },
            { what: "email confirmation", until: () => page.actionDialog.opened,
              then: () => {
                  test.check(test.drafts === 0, "email waits for consent")
                  page.actionDialog.confirm()
              } },
            { what: "email prepared", until: () => test.drafts === 1 && !page.actionDialog.visible,
              then: () => {
                  test.check(test.draftAddress === page.accounts[0].address, "draft uses list account")
                  test.check(!page.feedback.includes("unsubscribed"), "no fake unsubscribe success")
                  test.width = 480
              } },
            { what: "narrow layout", until: () => page.narrow && flow.accounts.length > 0,
              then: () => {
                  test.check(page.filtered.length === 1, "narrow view retains list")
                  flow.newSubscriptionEmail("mailto:leave@example.org?subject=Unsubscribe&body=Please%20remove%20me", flow.accounts[flow.accounts.length - 1].address)
              } },
            { what: "unsubscribe draft", until: () => flow.sheet.opened,
              then: () => {
                  const a = flow.accounts[flow.accounts.length - 1]
                  test.check(flow.sheetState.account === a.id, "composer is bound to the subscription account")
                  test.check(flow.sheetState.from === a.address, "composer uses the subscription address")
                  test.check(flow.sheetState.recipients[0].email === "leave@example.org", "unsubscribe recipient preserved")
                  test.check(flow.sheetState.text === "Please remove me", "unsubscribe text preserved")
                  flow.sheet.close()
              } },
            { what: "draft closed", until: () => !flow.sheet.visible,
              then: () => notice.dismiss() },
            { what: "missing account never falls back to another sender", until: () => !notice.visible,
              then: () => {
                  flow.newSubscriptionEmail("mailto:leave@example.org", "removed@example.org")
                  test.check(flow.awaiting === null && !flow.sheet.visible, "removed account cannot create a draft")
                  notice.dismiss()
              } },
            { what: "toast dismissed", until: () => !notice.visible && Subscriptions.ready,
              then: () => {
                  page.search.text = ""
                  page.backend = Subscriptions
                  Subscriptions.scan(false)
              } },
            { what: "native scanner publishes demo lists", until: () => !Subscriptions.busy && page.rows.length === page.accounts.length,
              then: () => {
                  test.check(test.opened === 1 && test.drafts === 1, "native detection has no unsubscribe side effects")
                  test.check(page.rows.every(r => r.website === "https://example.org/preferences"), "native parser finds header methods")
              } }
        ]
    }
}
