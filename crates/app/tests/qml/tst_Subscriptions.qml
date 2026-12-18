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
    property real mailAccount: -1
    property string mailSender: ""
    TestEvent { id: input }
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
        property string mailJson: '{"counts":null,"error":""}'
        property string status: ""
        property bool busy: false
        property bool ready: true
        property int scans: 0
        function scan(restart) { scans++; busy = true }
        function cancel() { busy = false; status = "Scan stopped." }
        function refresh() {}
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
        onMailRequested: (account, sender) => { test.mailAccount = account; test.mailSender = sender }
    }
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
        timeout: 10000
        steps: [
            { what: "demo accounts ready", until: () => page.accounts.length >= 2,
              then: () => {
                  const a = page.accounts[0]
                  fake.rowsJson = JSON.stringify([{account:a.id, address:a.address, identity:"news.example.org",
                      sender:"news@example.org", last_seen:1800000000, website:"https://example.org/out",
                      email:"mailto:leave@example.org?subject=Unsubscribe"},
                      {account:a.id, address:a.address, identity:"offers.example.org", sender:"offers@example.org",
                       last_seen:1800000000, website:"", email:""},
                      {account:page.accounts[1].id, address:page.accounts[1].address, identity:"events.example.org",
                       sender:"events@example.org", last_seen:1800000000, website:"", email:""}])
                  const counts = {}
                  counts[String(a.id) + "\nnews@example.org"] = 2
                  counts[String(page.accounts[1].id) + "\nevents@example.org"] = 1
                  counts[String(a.id) + "\nnews@Éxample.org"] = 4
                  fake.mailJson = JSON.stringify({counts:counts, error:""})
                  test.check(page.savedMail({account:a.id, sender:"NEWS@Éxample.org"}) === 4, "mail filter matches the store's address normalization")
                  test.check(test.opened === 0 && test.drafts === 0, "discovery never opens destinations")
                  page.mailFilter.value = "with"
              } },
            { what: "lists with mail", until: () => page.filtered.length === 2,
              then: () => page.mailFilter.value = "without" },
            { what: "remembered list without mail", until: () => page.filtered.length === 1,
              then: () => {
                  test.check(page.filtered[0].identity === "offers.example.org", "empty list remains available")
                  page.accountFilter.value = String(page.accounts[1].id)
              } },
            { what: "account and mail filters combine", until: () => page.filtered.length === 0,
              then: () => {
                  page.search.text = "missing"
                  page.showAll()
              } },
            { what: "show all resets every filter", until: () => page.filtered.length === 3,
              then: () => {
                  test.check(page.search.text === "" && page.accountFilter.value === "all" && page.mailFilter.value === "all", "all filters reset")
                  fake.mailJson = '{"counts":{},"error":""}'
                  page.mailFilter.value = "without"
              } },
            { what: "deleting all mail retains all lists", until: () => page.filtered.length === 3,
              then: () => {
                  test.check(page.rows.length === 3, "mail deletion does not delete the registry")
                  fake.mailJson = '{"counts":null,"error":"Could not read counts."}'
              } },
            { what: "unavailable counts never mean deleted mail", until: () => page.filtered.length === 0,
              then: () => page.showAll() },
            { what: "all remembered lists survive a count error", until: () => page.filtered.length === 3,
              then: () => {
                  fake.mailJson = '{"counts":{},"error":""}'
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
              then: () => {
                  const button = find(page, "subscriptionViewMail")
                  test.check(button !== null, "view mail is available even without saved mail")
                  if (button) input.mouseClick(button, button.width / 2, button.height / 2, Qt.LeftButton, Qt.NoModifier, -1)
                  test.check(test.mailAccount === page.accounts[0].id && test.mailSender === "news@example.org", "view mail sends the account and sender")
                  page.askAction(page.filtered[0], true)
              } },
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
                  page.mailFilter.value = "without"
              } },
            { what: "native counts can find remembered lists without mail", until: () => page.mailState.counts !== null && page.filtered.length === page.accounts.length - 1,
               then: () => page.showAll() }
        ]
    }
}
