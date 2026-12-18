import QtQuick
import Hyperbox
import "../../../ui/tests/support"

Item {
    id: test
    readonly property bool busy: driver.busy
    property var main
    property var shell
    property var subscriptions
    Component { id: windowComponent; Main {} }
    Component.onCompleted: main = windowComponent.createObject(test)
    onBusyChanged: if (!busy) main.destroy()
    function find(item, predicate) {
        if (!item) return null
        if (predicate(item)) return item
        if (item.item) {
            const loaded = find(item.item, predicate)
            if (loaded) return loaded
        }
        for (const child of item.children ?? []) {
            const result = find(child, predicate)
            if (result) return result
        }
        return null
    }
    function check(ok, text) { if (!ok) console.error("FAIL: " + text) }
    StepDriver {
        id: driver
        timeout: 15000
        windows: [test.main]
        steps: [
            { what: "mail ready", until: () => (shell = find(main.contentItem, i => i.compose && i.listOptions))?.accounts.length >= 2 && main.visible,
              then: () => main.openSettingsSection("Subscriptions") },
            { what: "subscription settings", until: () => main.settingsOpen
                    && (subscriptions = find(main.contentItem, i => i.title === "Subscriptions" && typeof i.mailRequested === "function")) !== null,
              then: () => subscriptions.mailRequested(shell.accounts[1].id, "news@example.org") },
            { what: "filter routed to mail", until: () => !main.settingsOpen && shell.threads.searching
                    && shell.query === 'from:"news@example.org"',
              then: () => {
                  check(shell.scope === shell.accounts[1].id && shell.folder === "", "settings action opens the right account")
                  shell.listPane.listView.forceActiveFocus()
              } }
        ]
    }
}
