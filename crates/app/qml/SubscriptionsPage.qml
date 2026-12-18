import QtQuick
import QtQuick.Layouts
import Hyperbox
import Hyperbox.Ui

SettingsPage {
    id: root
    title: qsTr("Subscriptions")
    lede: qsTr("Find mailing lists in your saved mail. Nothing is sent to a third-party service.")
    readonly property bool busy: scanDialog.visible || actionDialog.visible
    property var backend: Subscriptions
    property var openUrl: url => Qt.openUrlExternally(url)
    property var pending: null
    property bool restartScan: false
    property string feedback: ""
    readonly property var accounts: JSON.parse(MailService.accountsJson)
    readonly property var rows: JSON.parse(backend.rowsJson).filter(r => accounts.some(a => a.id === r.account))
    readonly property var mailState: JSON.parse(backend.mailJson)
    readonly property var filtered: rows.filter(r => (accountFilter.value === "all" || String(r.account) === accountFilter.value)
        && (mailFilter.value === "all" || (savedMail(r) !== null
            && (mailFilter.value === "with" ? savedMail(r) > 0 : savedMail(r) === 0)))
        && (r.identity + " " + r.sender + " " + r.address).toLowerCase().includes(search.text.trim().toLowerCase()))
    readonly property alias scanDialog: scanDialog
    readonly property alias actionDialog: actionDialog
    readonly property alias search: search
    readonly property alias accountFilter: accountFilter
    readonly property alias mailFilter: mailFilter
    signal emailRequested(string link, string address)
    signal mailRequested(real account, string sender)

    function savedMail(row) {
        if (mailState.counts === null) return null
        // Match SQLite's ASCII-only lower().
        const sender = row.sender.trim().replace(/[A-Z]/g, c => c.toLowerCase())
        return mailState.counts[String(row.account) + "\n" + sender] ?? 0
    }
    function showAll() {
        search.clearQuery()
        accountFilter.value = "all"
        mailFilter.value = "all"
    }
    function refreshMail() { if (visible && backend.ready) backend.refresh() }
    onVisibleChanged: refreshMail()
    onBackendChanged: refreshMail()
    Component.onCompleted: refreshMail()
    Connections {
        target: root.backend
        function onReadyChanged() { root.refreshMail() }
        function onRowsJsonChanged() { root.refreshMail() }
    }

    function askScan(restart) {
        restartScan = restart
        scanDialog.open()
    }
    function askAction(row, website) {
        pending = { row: row, website: website, url: website ? row.website : row.email }
        actionDialog.open()
    }

    SettingGroup {
        title: qsTr("Find subscriptions")
        subtitle: qsTr("Scans inspect original messages from your mail provider, up to 100 saved messages per account each time. Older mail not saved in Hyperbox is not included.")
        SettingCard {
            SettingRow {
                title: root.backend.busy ? qsTr("Scanning…") : qsTr("Scan saved mail")
                description: qsTr("Only List-Unsubscribe headers are used. Receipts without these headers are not subscriptions.")
                Button {
                    objectName: "subscriptionScan"
                    visible: !root.backend.busy
                    enabled: root.backend.ready && root.accounts.length > 0
                    text: root.rows.length ? qsTr("Continue scan") : qsTr("Scan mail")
                    onClicked: root.askScan(false)
                }
                Button {
                    visible: !root.backend.busy && (root.rows.length > 0 || root.backend.status !== "")
                    enabled: root.backend.ready
                    text: qsTr("Start again")
                    onClicked: root.askScan(true)
                }
                Button {
                    objectName: "subscriptionCancel"
                    visible: root.backend.busy
                    text: qsTr("Stop")
                    onClicked: root.backend.cancel()
                }
            }
            SettingRow {
                visible: root.backend.status !== ""
                title: qsTr("Scan status")
                details: Label {
                    Layout.fillWidth: true
                    text: root.backend.status
                    textFormat: Text.PlainText
                    wrapMode: Text.WrapAnywhere
                    color: Theme.fgSubtle
                    style: Theme.text.row
                    Accessible.role: Accessible.StaticText
                }
            }
        }
    }

    SettingGroup {
        title: qsTr("Remembered lists · %1").arg(root.rows.length)
        subtitle: qsTr("Deleting mail does not remove a remembered list or unsubscribe you. Mail counts and View mail use the sender and account; several lists can share a sender. Counts exclude Trash.")
        SearchField {
            id: search
            objectName: "subscriptionSearch"
            Layout.fillWidth: true
            Layout.bottomMargin: 12
            placeholderText: qsTr("Search subscriptions")
            kbd: ""
        }
        GridLayout {
            Layout.fillWidth: true
            Layout.fillHeight: false
            Layout.bottomMargin: 16
            columns: root.narrow ? 1 : 2
            columnSpacing: 12
            rowSpacing: 12
            Select {
                id: accountFilter
                Layout.fillWidth: true
                label: qsTr("Account")
                options: [{value: "all", label: qsTr("All accounts")}].concat(root.accounts.map(a => ({value: String(a.id), label: a.address})))
                value: "all"
                onActivated: v => value = v
            }
            Select {
                id: mailFilter
                objectName: "subscriptionMailFilter"
                Layout.fillWidth: true
                label: qsTr("Mail from sender")
                options: [
                    {value: "all", label: qsTr("All remembered lists")},
                    {value: "with", label: qsTr("With mail")},
                    {value: "without", label: qsTr("Without mail")}
                ]
                value: "all"
                onActivated: v => value = v
            }
        }
        GridLayout {
            Layout.fillWidth: true
            Layout.fillHeight: false
            Layout.bottomMargin: 16
            columns: root.narrow ? 1 : 3
            Label {
                Layout.fillWidth: true
                text: qsTr("%1 of %2 lists").arg(root.filtered.length).arg(root.rows.length)
                style: Theme.text.row
                color: Theme.fgSubtle
            }
            Button {
                Layout.fillWidth: root.narrow
                objectName: "subscriptionShowAll"
                text: qsTr("Show all lists")
                onClicked: root.showAll()
            }
            Button {
                Layout.fillWidth: root.narrow
                text: qsTr("Refresh counts")
                enabled: root.backend.ready
                onClicked: root.backend.refresh()
            }
        }
        Label {
            Layout.fillWidth: true
            Layout.bottomMargin: 12
            visible: root.mailState.error !== ""
            text: root.mailState.error
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            style: Theme.text.row
            color: Theme.danger
        }
        SettingCard {
            visible: root.filtered.length === 0
            SettingRow {
                title: root.rows.length ? qsTr("No matching subscriptions") : qsTr("No subscriptions detected yet")
                description: root.rows.length ? qsTr("Choose Show all lists to clear the filters. Remembered lists are kept even when their mail is deleted.") : qsTr("Choose Scan mail to inspect saved messages. No unsubscribe links are opened during a scan.")
            }
        }
        Repeater {
            model: root.filtered
            delegate: SettingCard {
                id: card
                required property var modelData
                Layout.bottomMargin: 12
                SettingRow {
                    title: card.modelData.identity
                    titleLabel.textFormat: Text.PlainText
                    details: Label {
                        Layout.fillWidth: true
                        text: qsTr("From: %1\nAccount: %2\nLast received: %3").arg(card.modelData.sender)
                            .arg(card.modelData.address).arg(new Date(card.modelData.last_seen * 1000).toLocaleDateString(Qt.locale(), Locale.ShortFormat))
                            + "\n" + (root.savedMail(card.modelData) === null ? qsTr("Mail count unavailable")
                                : root.savedMail(card.modelData) === 0 ? qsTr("No mail outside Trash · list remembered")
                                : qsTr("%n message(s) from this sender outside Trash", "", root.savedMail(card.modelData)))
                        textFormat: Text.PlainText
                        wrapMode: Text.WrapAnywhere
                        style: Theme.text.row
                        color: Theme.fgSubtle
                    }
                    Button {
                        objectName: "subscriptionWebsite"
                        visible: card.modelData.website !== ""
                        text: qsTr("Open website…")
                        Accessible.name: qsTr("Unsubscribe on website for %1").arg(card.modelData.identity)
                        onClicked: root.askAction(card.modelData, true)
                    }
                    Button {
                        objectName: "subscriptionEmail"
                        visible: card.modelData.email !== ""
                        text: qsTr("Prepare email…")
                        Accessible.name: qsTr("Prepare unsubscribe email for %1").arg(card.modelData.identity)
                        onClicked: root.askAction(card.modelData, false)
                    }
                }
                SettingRow {
                    title: qsTr("Mail from this sender")
                    description: qsTr("Search this account. Other lists from the same sender may appear.")
                    Button {
                        objectName: "subscriptionViewMail"
                        text: qsTr("View mail")
                        Accessible.name: qsTr("View mail from %1").arg(card.modelData.identity)
                        onClicked: root.mailRequested(card.modelData.account, card.modelData.sender)
                    }
                }
                SettingRow {
                    title: qsTr("No supported unsubscribe method")
                    description: qsTr("Use the sender’s own subscription settings. Hyperbox does not use unverified one-click requests.")
                    visible: card.modelData.website === "" && card.modelData.email === ""
                }
            }
        }
        Label {
            Layout.fillWidth: true
            visible: root.feedback !== ""
            text: root.feedback
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            style: Theme.text.row
            color: Theme.fgSubtle
        }
    }

    Dialog {
        id: scanDialog
        objectName: "subscriptionScanDialog"
        title: qsTr("Scan saved mail for subscriptions?")
        body: qsTr("Hyperbox downloads original messages from your connected accounts to inspect list headers. Results and unsubscribe links stay in this profile. No messages are changed and no unsubscribe requests are sent.")
        confirmText: qsTr("Scan mail")
        onAccepted: root.backend.scan(root.restartScan)
    }
    Dialog {
        id: actionDialog
        objectName: "subscriptionActionDialog"
        title: root.pending?.website ? qsTr("Open unsubscribe website?") : qsTr("Prepare unsubscribe email?")
        body: root.pending?.website
            ? qsTr("This link was supplied by the sender, not verified by Hyperbox. The site receives your IP address and may unsubscribe you immediately. Check the destination before continuing.")
            : qsTr("Hyperbox opens a draft from this account. Review the recipient and text, then send it yourself. No email is sent now.")
        confirmText: root.pending?.website ? qsTr("Open website") : qsTr("Prepare email")
        enterConfirms: false
        fields: Label {
            Layout.fillWidth: true
            text: (root.pending?.row.address ?? "") + "\n" + String(root.pending?.url ?? "").slice(0, 400)
                + (String(root.pending?.url ?? "").length > 400 ? "…" : "")
            textFormat: Text.PlainText
            wrapMode: Text.WrapAnywhere
            style: Theme.text.row
            color: Theme.fg
        }
        onAccepted: {
            if (!root.pending || !root.accounts.some(a => a.id === root.pending.row.account)) return
            if (root.pending.website) {
                root.feedback = root.openUrl(root.pending.url) ? qsTr("Website opened. Unsubscribe status is not known.") : qsTr("The website could not be opened.")
            } else {
                root.emailRequested(root.pending.url, root.pending.row.address)
                root.feedback = qsTr("Email requested. Review and send the draft to request removal.")
            }
        }
    }
}
