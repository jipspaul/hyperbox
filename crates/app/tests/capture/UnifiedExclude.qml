import QtQuick
import QtQuick.Templates as T
import QtCore
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// "Show in Unified Inbox" on the real window (Main.qml) in the demo: the first account is turned
// out of the unified mailboxes, then the view is captured. Prints the Unified Inbox's threads and
// counts before and after. The out file's name picks the view, the theme and the window size:
//   hyperbox-capture file://$PWD/crates/app/tests/capture/UnifiedExclude.qml <dir>/inbox-dark-1440x900.png 1440 900 dark
// Views: inbox (the Unified Inbox), account (the first account's page in Settings).
Item {
    id: test
    readonly property bool busy: true
    readonly property var args: Qt.application.arguments.filter(a => !a.startsWith("-qmljsdebugger="))
    readonly property string out: args[2]
    readonly property var parts: String(out).split("/").pop().replace(/\.png$/, "").match(/^(\w+)-(dark|light)-(\d+)x(\d+)$/)
    readonly property string view: parts[1]
    readonly property int windowWidth: Number(parts[3])
    readonly property int windowHeight: Number(parts[4])

    Settings { id: look; location: AppInfo.settingsFile; category: "appearance" }
    Component.onCompleted: {
        look.setValue("mode", parts[2])
        look.setValue("theme", "hyperbox")
        look.setValue("motion", "full")
        look.sync()
        mainLoader.active = true
    }
    Loader {
        id: mainLoader
        active: false
        sourceComponent: Main { width: test.windowWidth; height: test.windowHeight }
    }
    readonly property var main: mainLoader.item
    Item { id: probe; parent: test.main ? test.main.contentItem : null; readonly property var overlay: T.Overlay.overlay }
    LayoutAudit { id: audit }

    function find(item, test) {
        if (!item || !item.visible) return null
        if (test(item)) return item
        for (const child of item.children) {
            const found = find(child, test)
            if (found) return found
        }
        return null
    }
    function shell() { return find(main.contentItem, i => i.compose !== undefined && i.openGlobalMore !== undefined) }
    function pages() { return find(main.contentItem, i => i.sectionPages !== undefined && i.openAccount !== undefined) }
    function accounts() { return JSON.parse(MailService.accountsJson) }
    function report(when) {
        const s = shell()
        console.log(when + ": threads " + s.threads.threadCount + ", unified unread " + s.nav.unified
            + ", new " + s.newTotal + ", accounts in " + JSON.stringify(s.nav.accounts.map(a => [a.name, a.unified])))
    }

    property bool shot: false
    function shoot() {
        if (shot) return
        shot = true
        audit.run(main, probe.overlay)
        main.contentItem.grabToImage(result => {
            if (!result.saveToFile(test.out)) console.error("cannot write " + test.out)
            Qt.quit()
        })
    }
    property double mark: 0
    function since(ms) { return Date.now() - mark > ms }
    StepDriver {
        windows: test.main ? [test.main] : []
        timeout: 20000
        steps: [
            { what: "the window is up", until: () => !!test.main && !!test.main.contentItem && !!test.shell(), then: () => { test.main.width = test.windowWidth; test.main.height = test.windowHeight } },
            { what: "the mail is there", until: () => !!test.shell().mailboxChosen && test.shell().threads.threadCount > 0, then: () => { test.mark = Date.now() } },
            { what: "the list settled", until: () => test.since(800), then: () => {
                test.report("before")
                MailService.setAccountUnified(test.accounts()[0].id, false)
            } },
            { what: "the setting is saved", until: () => test.accounts()[0].unified === false, then: () => { test.mark = Date.now() } },
            { what: "the list changed", until: () => test.since(1200), then: () => {
                test.report("after")
                if (test.view === "account") {
                    main.openSettingsSection(qsTr("Accounts"))
                    Qt.callLater(() => test.pages().openAccount(test.accounts()[0].id))
                }
                test.mark = Date.now()
            } },
            { what: "settled", until: () => test.since(1200), then: () => test.shoot() }
        ]
    }
}
