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
    readonly property var filtered: rows.filter(r => (accountFilter.value === "all" || String(r.account) === accountFilter.value)
        && (r.identity + " " + r.sender + " " + r.address).toLowerCase().includes(search.text.trim().toLowerCase()))
    readonly property alias scanDialog: scanDialog
    readonly property alias actionDialog: actionDialog
    readonly property alias search: search
    signal emailRequested(string link, string address)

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
        title: qsTr("Detected lists · %1").arg(root.rows.length)
        subtitle: qsTr("A detected list is not proof of an active subscription. Opening a site or preparing an email does not confirm that you are unsubscribed.")
        SearchField {
            id: search
            objectName: "subscriptionSearch"
            Layout.fillWidth: true
            Layout.bottomMargin: 12
            placeholderText: qsTr("Search subscriptions")
            kbd: ""
        }
        Select {
            id: accountFilter
            Layout.fillWidth: true
            Layout.bottomMargin: 16
            label: qsTr("Account")
            options: [{value: "all", label: qsTr("All accounts")}].concat(root.accounts.map(a => ({value: String(a.id), label: a.address})))
            value: "all"
            onActivated: v => value = v
        }
        SettingCard {
            visible: root.filtered.length === 0
            SettingRow {
                title: root.rows.length ? qsTr("No matching subscriptions") : qsTr("No subscriptions detected yet")
                description: root.rows.length ? qsTr("Try another search or account.") : qsTr("Choose Scan mail to inspect saved messages. No unsubscribe links are opened during a scan.")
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
