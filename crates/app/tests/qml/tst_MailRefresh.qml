// env: HYPERBOX_DEMO_STATE=refresh-slow
import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

Item {
    id: test
    width: 1440
    height: 900
    readonly property bool busy: driver.busy
    property var button: null
    property var glyph: null
    property real angle: 0
    property real endedAngle: 0
    property double started: 0
    property double sampled: 0
    AppShell { id: shell; anchors.fill: parent; frameWidth: test.width }
    ListModel { id: empty }
    ListPane {
        id: probe
        anchors.fill: parent
        model: empty
        title: "Inbox"
        visible: false
        refreshAvailable: true
    }
    TestEvent { id: input }
    SignalSpy { id: refresh; target: shell.listPane; signalName: "refreshClicked" }
    function check(ok, text) { if (!ok) console.error("FAIL: " + text) }
    function find(item, name) {
        if (item.objectName === name) return item
        for (const child of item.children) {
            const found = find(child, name)
            if (found) return found
        }
        return null
    }
    function click() {
        input.mouseClick(button, button.width / 2, button.height / 2, Qt.LeftButton, Qt.NoModifier, -1)
    }
    StepDriver {
        id: driver
        timeout: 5000
        onBusyChanged: if (!busy) Theme.motionScale = 0
        steps: [
            { what: "demo accounts are synced", layout: false, until: () => shell.thread !== null
                    && test.find(shell, "refreshMailButton")?.enabled,
              then: () => {
                  Theme.motionScale = 1
                  test.button = test.find(shell, "refreshMailButton")
                  test.glyph = test.find(test.button, "refreshMailIcon")
                  test.started = Date.now()
                  test.click()
                  test.check(refresh.count === 1, "button requests a refresh")
              } },
            { what: "real sync disables the button and turns the icon", layout: false,
              until: () => shell.listPane.refreshing && test.glyph.rotation > 0 && test.glyph.rotation < 360,
              then: () => {
                  test.check(!test.button.enabled, "refresh is disabled while syncing")
                  test.check(test.button.tooltip === "Syncing…", "sync tooltip reflects the engine")
                  test.angle = test.glyph.rotation
                  test.sampled = Date.now()
                  test.click()
                  test.check(refresh.count === 1, "disabled button does not repeat the request")
              } },
            { what: "icon keeps turning while syncing", layout: false,
              until: () => Date.now() - test.sampled > 150 && test.glyph.rotation !== test.angle,
              then: () => test.check(shell.listPane.refreshing, "demo round stays syncing for observation") },
            { what: "the demo round completes", layout: false, until: () => !shell.listPane.refreshing,
              then: () => {
                  test.check(Date.now() - test.started >= 2500, "refresh-slow is a roughly three-second round")
                  test.check(test.button.enabled, "sync completion enables refresh without waiting for motion")
              } },
            { what: "the current turn finishes", layout: false, until: () => !test.button.turning,
              then: () => {
                  test.check(test.glyph.rotation === 360, "sync ends on a complete turn, not a reset")
                  test.sampled = Date.now()
              } },
            { what: "the stopped icon stays still", layout: false, until: () => Date.now() - test.sampled > 150,
              then: () => {
                  test.check(test.glyph.rotation === 360, "no animation remains after sync")
                  shell.visible = false
                  probe.visible = true
                  test.button = test.find(probe, "refreshMailButton")
                  test.glyph = test.find(test.button, "refreshMailIcon")
                  test.click()
                  probe.refreshing = true
                  probe.refreshing = false
              } },
            { what: "a refresh shorter than one frame still gives feedback", layout: false,
              until: () => test.glyph.rotation > 0 && test.glyph.rotation < 360,
              then: () => {
                  test.check(!probe.refreshing && test.button.enabled, "animation does not hold the sync or button")
                  test.angle = test.glyph.rotation
                  test.sampled = Date.now()
              } },
            { what: "a second quick click does not reset an unfinished turn", layout: false,
              until: () => Date.now() - test.sampled > 100 && test.glyph.rotation > test.angle,
              then: () => {
                  test.angle = test.glyph.rotation
                  test.click()
                  test.check(test.glyph.rotation >= test.angle, "repeat click does not jump back to zero")
              } },
            { what: "the fast refresh finishes a full turn", layout: false, until: () => !test.button.turning,
              then: () => {
                  test.check(test.glyph.rotation === 360, "fast refresh completes one whole turn")
                  probe.refreshing = true
              } },
            { what: "an automatic sync turns without a click", layout: false,
              until: () => test.glyph.rotation > 0 && test.glyph.rotation < 360,
              then: () => {
                  test.angle = test.glyph.rotation
                  probe.refreshing = false
                  test.endedAngle = test.glyph.rotation
                  test.check(test.endedAngle === test.angle && test.button.turning, "sync completion does not snap the icon")
              } },
            { what: "automatic sync finishes its current turn", layout: false, until: () => !test.button.turning,
              then: () => {
                  test.check(test.glyph.rotation === 360, "automatic sync ends on a full turn")
                  Theme.motionScale = 0
                  probe.refreshing = true
                  test.angle = test.glyph.rotation
                  test.sampled = Date.now()
              } },
            { what: "reduced motion remains static during sync", layout: false, until: () => Date.now() - test.sampled > 150,
              then: () => {
                  test.check(!test.button.turning && test.glyph.rotation === test.angle, "reduced motion does not turn")
                  test.check(!test.button.enabled && test.button.tooltip === "Syncing…", "static sync still has feedback")
                  Theme.motionScale = 1
              } },
            { what: "motion resumes while syncing", layout: false,
              until: () => test.glyph.rotation > 0 && test.glyph.rotation < 360,
              then: () => {
                  probe.visible = false
                  test.angle = test.glyph.rotation
                  test.sampled = Date.now()
              } },
            { what: "a hidden button stops immediately", layout: false, until: () => Date.now() - test.sampled > 150,
              then: () => {
                  test.check(!test.button.turning && test.glyph.rotation === test.angle, "hidden animation does not run")
                  probe.visible = true
              } },
            { what: "showing a syncing button resumes motion", layout: false,
              until: () => test.button.turning && test.glyph.rotation > 0 && test.glyph.rotation < 360,
              then: () => {
                  probe.refreshing = false
                  probe.refreshAvailable = false
                  test.check(!test.button.visible && !test.button.turning, "no accounts hides and stops the control")
                  Theme.motionScale = 0
                  probe.visible = false
                  shell.visible = true
              } }
        ]
    }
}
