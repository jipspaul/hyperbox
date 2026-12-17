import QtQuick
import QtTest
import Hyperbox.Ui
import Hyperbox.Render
import "../../../ui/tests/support"

// The images a reply quotes by `cid:` (an Outlook reply: image001.png, image002.png in the folded
// quote) are parts of the mail: the page asks the reader for them when its quote opens, with
// remote images off, and never shows their file names. A part that comes draws in its place; one
// the reader cannot find draws a quiet box of the image's size.
Item {
    id: test
    width: 600
    height: 800
    readonly property bool busy: driver.busy
    readonly property string image: "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAoAAAAFCAIAAADzBuo/AAAAEklEQVR4nGP4z8CAB+GTo7U0AEcnMc9o0FB3AAAAAElFTkSuQmCC"
    readonly property string first: "cid:image001.png@01DB1234.56789AB0"
    readonly property string second: "cid:image002.png@01DB1234.56789AB0"
    function body() {
        return "<!doctype html><html><head><style>body{margin:0;font:16px/22px sans-serif}"
            + "details{display:block}details.hb-quote>summary{display:inline-block;height:20px;padding:0 8px}"
            + "details.hb-quote:not([open])>*:not(summary){display:none}details.hb-quote[open]>summary{display:none}"
            + "</style></head><body><p>See the chart below.</p>"
            + "<details class=\"hb-quote\" id=\"hb-quote-0\"><summary>Show quoted text</summary><blockquote>"
            + "<p>From: Karim</p><p><img src=\"" + test.first + "\" width=\"200\" height=\"100\" alt=\"image001.png\"></p>"
            + "<p><img src=\"" + test.second + "\" width=\"80\" height=\"40\" alt=\"image002.png\"></p>"
            + "<p><img src=\"https://example.com/remote.png\" width=\"50\" height=\"50\"></p>"
            + "</blockquote></details></body></html>"
    }
    MailDocument { id: page; width: 600; images: false; defaultFont: Theme.text.body.font }
    TestEvent { id: input }
    property var asked: []
    Connections {
        target: page
        function onImageRequested(url) { test.asked.push(url.toString()) }
    }
    function check(ok, msg) { if (!ok) console.error("FAIL: " + msg) }
    function drawn() { return page.ops().filter(o => o.op === "image") }
    function boxes() { return page.ops().filter(o => o.op === "fill" && Math.abs(o.width - 80) < 1 && Math.abs(o.height - 40) < 1) }

    StepDriver {
        id: driver
        timeout: 8000
        steps: [
            { what: "a reply with a folded quote", then: () => { page.listenForImages(true); page.html = test.body() } },
            { what: "the quote opens on a click of its summary", until: () => page.measured && page.probe("Show quoted text").text !== undefined, then: () => {
                const summary = page.probe("Show quoted text")
                input.mouseClick(page, summary.x + summary.width / 2, summary.y + summary.height / 2, Qt.LeftButton, Qt.NoModifier, -1)
            } },
            { what: "the quote asks for its parts, never the remote image", until: () => page.probe("From: Karim").text !== undefined && test.asked.length >= 2, then: () => {
                check(test.asked.includes(test.first) && test.asked.includes(test.second), "both parts are asked for: " + JSON.stringify(test.asked))
                check(!test.asked.some(u => u.startsWith("http")), "remote images stay off: " + JSON.stringify(test.asked))
                check(page.probe("image001.png").text === undefined && page.probe("image002.png").text === undefined, "no file name shows while the parts are on their way")
                page.supplyImage(test.first, test.image)
                page.supplyImage(test.second, "")
            } },
            { what: "the part draws, and the missing one is a box", until: () => test.drawn().length === 1 && test.boxes().length === 1, then: () => {
                const shown = test.drawn()[0]
                check(Math.abs(shown.width - 200) < 1 && Math.abs(shown.height - 100) < 1, "the part draws at its 200 x 100: " + JSON.stringify([shown.width, shown.height]))
                check(test.boxes()[0].color.a < 0.2, "the box is quiet: " + test.boxes()[0].color)
                check(page.probe("image001.png").text === undefined && page.probe("image002.png").text === undefined, "no file name shows")
            } },
        ]
    }
}
