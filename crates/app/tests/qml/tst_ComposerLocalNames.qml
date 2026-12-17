import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// Files on this computer with a space or Arabic letters in their names: each one previews at
// once, with no "Downloading". A url property reads "a b.pdf" and the same url from a signal
// "a%20b.pdf"; the preview once waited for a result under the other spelling forever. A dropped
// folder goes as one .zip with a toast, and the More menu has "Attach folder…". An Arabic name
// keeps its extension on the right.
Item {
    id: test
    readonly property bool busy: driver.busy
    readonly property var flow: shell.compose
    readonly property var sheet: flow.sheet
    readonly property var preview: flow.attachmentPreview
    readonly property url pdf: Qt.resolvedUrl("../fixtures/spaced names/Lease 2027 v2.pdf")
    readonly property url notes: Qt.resolvedUrl("../fixtures/spaced names/ملاحظات الاجتماع.txt")
    readonly property url folder: Qt.resolvedUrl("../fixtures/spaced names/Trip photos")
    AppShell { id: shell; anchors.fill: parent }
    TestCase { id: input; when: false }

    function check(ok, detail) { if (!ok) console.error("FAIL: " + detail) }
    function chip(i) { return sheet.attachmentChipAt(i) }
    function files() { return flow.sheetState?.attachments ?? [] }
    function find(item, match) {
        for (const c of item?.contentChildren ?? item?.children ?? []) {
            if (match(c)) return c
            const found = find(c, match)
            if (found) return found
        }
        return null
    }
    function menu() { const m = flow.bookingMenu(); return m.onMenu.visible ? m.onMenu : m.offMenu }
    StepDriver {
        id: driver
        interval: 30
        timeout: 15000
        steps: [
            { what: "a thread is open", until: () => !!shell.thread, then: () => flow.newMessage() },
            { what: "the sheet opens", until: () => sheet.opened, then: () => sheet.filesDropped([pdf, notes, folder]) },
            { what: "the three files are in the draft", until: () => files().length === 3 && files().every(f => f.state === "ready")
                  && chip(0)?.previewable && chip(0).opacity === 1, then: () => {
                check(files()[2].name === "Trip photos.zip" && files()[2].size > 0, "the folder is a zip: " + JSON.stringify(files()[2]))
                check(flow.toast.message === "Hyperbox attached Trip photos as Trip photos.zip",
                      "the zip toast: " + flow.toast.message)
                check(Format.fileName("ملاحظات الاجتماع.txt") === "\u200e\u2068ملاحظات الاجتماع\u2069.txt"
                      && Format.fileName("Lease 2027 v2.pdf") === "Lease 2027 v2.pdf", "file names keep the extension on the right")
                input.mouseClick(sheet.moreButton)
            } },
            { what: "the More menu opens", until: () => menu().opened, then: () => {
                const item = find(menu().contentItem, c => c.objectName === "attachFolderItem")
                check(item && item.visible && item.text === "Attach folder…", "the More menu has Attach folder")
                input.keyClick(Qt.Key_Escape)
            } },
            { what: "the More menu closes", until: () => !flow.bookingMenu().visibleMenu,
              then: () => input.mouseClick(chip(0), 18, chip(0).height / 2) },
            { what: "the pdf shows", until: () => preview.opened && preview.phase === "ready" && preview.contentReady,
              then: () => input.keyClick(Qt.Key_Right) },
            { what: "the Arabic text file shows", until: () => preview.contentReady && preview.viewer?.text?.startsWith("Agenda for Monday"),
              then: () => input.keyClick(Qt.Key_Right) },
            { what: "the zip has its card", until: () => preview.phase === "unsupported", then: () => input.keyClick(Qt.Key_Escape) },
            { what: "the preview closes", until: () => !preview.visible, then: () => sheet.close() },
            { what: "the sheet closes", until: () => !sheet.visible },
        ]
    }
}
