// env: QSG_USE_SIMPLE_ANIMATION_DRIVER=1
import QtQuick
import Hyperbox.Ui
import "support"

// Run by crates/app/tests/qml.rs. A reply on its way moves its thread to the top of the list
// (ListPane `rowMotion`): for that one model change every row whose place moved slides from its
// old place on the smooth spring, both ways, and the row that moves up is raised over the others;
// no ListView transition takes part. A reload in the middle of the slide leaves no row moved and
// no row of another thread; a row the view pools mid-slide stops, and is at rest when reused. Without
// `rowMotion` rows change places at once, and an armed list that gets no change disarms after 1 s.
// `sendRows` give a row its send status before its draft line; `pendingTop` shows a skeleton row
// at the top.
Item {
    id: test
    width: 420
    height: 700
    readonly property bool busy: driver.busy

    function check(ok, what) {
        if (!ok) console.error("FAIL: " + what)
    }

    ListModel { id: threads }
    ListPane {
        id: pane
        anchors.fill: parent
        model: threads
    }

    function fill(ids) {
        threads.clear()
        for (const id of ids)
            threads.append({ threadId: id, from: "Sender " + id, subject: "Subject " + id, snippet: "Snippet", time: "09:4" + (id % 10) })
    }
    function range(from, to) {
        const out = []
        for (let i = from; i <= to; ++i) out.push(i)
        return out
    }
    function row(index) { return pane.listView.itemAtIndex(index) }
    // The running slide of a row (its motions are made the first time it moves).
    function slides(item) {
        const found = []
        const open = a => {
            if (a instanceof ParallelAnimation || a instanceof SequentialAnimation)
                for (let i = 0; i < a.animations.length; i++) open(a.animations[i])
            else found.push(a)
        }
        const parts = item.motion
        if (parts)
            for (let i = 0; i < parts.data.length; i++)
                if (parts.data[i] instanceof Animation && parts.data[i].running) open(parts.data[i])
        return found.filter(a => a instanceof YAnimator)
    }
    // Rows the list shows that are moved, raised, not the model's row at their index, or overlap.
    function problems() {
        const view = pane.listView
        const out = []
        const shown = []
        for (const child of view.contentItem.children) {
            if (child.pooled === undefined || child.pooled || !child.visible) continue
            if (child.y + child.height <= view.contentY || child.y >= view.contentY + view.height) continue
            shown.push(child)
            if (child.background.y !== child.topInset || child.contentItem.y !== child.topPadding || child.raised)
                out.push("a row the slide left moved: " + child.from)
            if (slides(child).length) out.push("a row still slides: " + child.from)
        }
        shown.sort((a, b) => a.y - b.y)
        for (let k = 1; k < shown.length; ++k)
            if (shown[k].y < shown[k - 1].y + shown[k - 1].height)
                out.push("rows overlap: " + shown[k - 1].from + " and " + shown[k].from)
        for (let i = 0; i < threads.count; ++i) {
            const item = view.itemAtIndex(i)
            if (item && item.from !== "Sender " + threads.get(i).threadId)
                out.push("row " + i + " shows " + item.from)
        }
        return out
    }
    property var before: []
    property var sliding: []
    property var pooledRows: []
    property real reloadAt: 0
    property real armedAt: 0

    StepDriver {
        id: driver
        timeout: 4000
        steps: [
            { what: "a list", then: () => {
                  Theme.motionScale = 1
                  test.fill(test.range(1, 40))
              } },
            { what: "your reply moves its thread to the top", until: () => test.row(5) !== null, then: () => {
                  const view = pane.listView
                  check(view.add === null && view.remove === null && view.displaced === null && view.move === null
                        && view.populate === null && view.addDisplaced === null && view.moveDisplaced === null
                        && view.removeDisplaced === null, "the list has no transition")
                  test.before = test.range(0, 6).map(i => test.row(i))
                  pane.rowMotion = true
                  threads.move(4, 0, 1)
              } },
            { what: "the rows it passed slide down, it slides up raised", then: () => {
                  const step = test.row(1).y - test.row(0).y
                  const moved = test.before[4]
                  check(test.row(0) === moved, "the moved row keeps its delegate")
                  const up = test.slides(moved)
                  check(up.length === 3 && up.every(a => a.from - a.to === 4 * step && a.duration === Theme.spring.smooth.duration),
                        "it slides up from its old place, 4 rows, on the smooth spring: " + up.map(a => a.from - a.to))
                  check(moved.raised && moved.z === 2, "raised over the rows it passes")
                  for (let i = 0; i < 4; ++i) {
                      const down = test.slides(test.before[i])
                      check(down.length === 3 && down.every(a => a.from - a.to === -step),
                            "row " + i + " slides down from one row up: " + down.map(a => a.from - a.to))
                      check(!test.before[i].raised, "row " + i + " is not raised")
                  }
                  check(test.slides(test.before[5]).length === 0 && test.slides(test.before[6]).length === 0,
                        "the rows after it stay")
              } },
            { what: "the change is one: rowMotion goes off", then: () => check(!pane.rowMotion, "rowMotion is off after the change") },
            { what: "the slide ends at rest", until: () => test.range(0, 6).every(i => test.slides(test.row(i)).length === 0),
              then: () => {
                  const found = test.problems()
                  check(found.length === 0, found.join("; "))
                  check(test.row(0).z === test.row(1).z, "lowered at the end")
                  pane.rowMotion = true
                  threads.move(9, 0, 1)
                  test.reloadAt = Date.now() + 100
              } },
            { what: "a reload 100 ms into the slide", layout: false, until: () => Date.now() >= test.reloadAt, then: () => {
                  check(test.slides(test.row(0)).length === 3, "the row still slides at 100 ms")
                  test.fill(test.range(1, 40).reverse())
              } },
            { what: "no row moved and no row of another thread", timeout: 2000,
              until: () => test.problems().length === 0, then: () => {
                  pane.rowMotion = true
                  threads.move(20, 0, 1)
              } },
            { what: "rows that the view pools and reuses mid-slide", layout: false, then: () => {
                  test.sliding = pane.listView.contentItem.children.filter(c => c.pooled === false && test.slides(c).length > 0)
                  check(test.sliding.length > 10, "rows slide: " + test.sliding.length)
                  pane.listView.contentY = pane.listView.contentHeight - pane.listView.height
              } },
            { what: "scrolled to the end", then: () => {
                  test.pooledRows = test.sliding.filter(c => c.pooled === true)
                  check(test.pooledRows.length > 0, "the view pooled sliding rows")
                  check(test.pooledRows.every(c => test.slides(c).length === 0), "a pooled row stops sliding")
                  pane.listView.contentY = pane.listView.originY - pane.listView.topMargin
              } },
            { what: "rows reused from the pool are at rest at once", then: () => {
                  const reused = pane.listView.contentItem.children.filter(c => c.pooled === false && c.visible && test.pooledRows.includes(c))
                  check(reused.every(c => test.slides(c).length === 0 && c.background.y === c.topInset
                                     && c.contentItem.y === c.topPadding && !c.raised), "a reused row is at rest")
              } },
            { what: "every row at rest", timeout: 2000, until: () => test.problems().length === 0, then: () => {
                  threads.move(6, 0, 1)
              } },
            { what: "without rowMotion rows change places at once", layout: false,
              then: () => check(test.range(0, 7).every(i => test.slides(test.row(i)).length === 0), "no row slides") },
            { what: "an armed list with no change", then: () => {
                  pane.rowMotion = true
                  test.armedAt = Date.now()
              } },
            { what: "disarms after 1 s", timeout: 2000, until: () => !pane.rowMotion, then: () => {
                  check(Date.now() - test.armedAt >= 900, "it stayed armed about 1 s: " + (Date.now() - test.armedAt) + " ms")
                  const id = threads.get(2).threadId
                  pane.replyDraftThreads = { [id]: true }
                  pane.sendRows = { [id]: { status: "countdown", seconds: 7 } }
              } },
            { what: "a send status comes before the draft line", then: () => {
                  check(test.row(2).status === "countdown" && test.row(2).seconds === 7, "the countdown, got " + test.row(2).status)
                  check(test.row(2).statusMotion, "a thread row crossfades its send status")
                  pane.sendRows = {}
              } },
            { what: "the draft line once the send is gone", until: () => test.row(2).shownStatus === "draft", then: () => {
                  pane.listView.contentY = 300
                  pane.pendingTop = true
              } },
            { what: "a skeleton row at the top, in view", then: () => {
                  const view = pane.listView, head = view.headerItem
                  check(head && head.objectName === "pendingTopRow" && head.visible, "the header row")
                  const skeleton = head ? head.children.find(c => c instanceof ThreadRowSkeleton) : null
                  check(skeleton && skeleton.visible && skeleton.rows === 1, "a ThreadRowSkeleton row shows at once")
                  check(head.mapToItem(view, 0, 0).y === view.topMargin, "it is where the first row shows: " + head.mapToItem(view, 0, 0).y)
                  check(test.row(0).y === head.y + head.height, "the first row is under it, a row's gap away")
                  pane.pendingTop = false
              } },
            { what: "no skeleton row", then: () => {
                  const view = pane.listView
                  check(view.headerItem === null, "the header row is gone")
                  check(test.row(0).mapToItem(view, 0, 0).y === view.topMargin, "the first row is back at the top: " + test.row(0).mapToItem(view, 0, 0).y)
              } },
        ]
    }
}
