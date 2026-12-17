import QtQuick
import Hyperbox.Ui
import "support"

// A SendShell on a bouncy spring passes its end before it settles: its quad holds the surface
// and its reach at every point of the way, also past `to`.
Item {
    id: test
    readonly property bool busy: driver.busy
    width: 800
    height: 400
    function check(ok, what) { if (!ok) driver.fail(what) }

    SendShell {
        id: shell
        spring: Theme.spring.bouncy
        fromLevel: null
        toLevel: null
        from: Qt.rect(20, 40, 100, 50)
        to: Qt.rect(420, 240, 200, 80)
    }

    StepDriver {
        id: driver
        steps: [
            { what: "the quad holds the whole way", then: () => {
                  const q = shell.quad
                  let past = false
                  for (let i = 0; i <= 100; i++) {
                      const p = shell.wayAt(i / 100)
                      past = past || p > 1
                      const at = (a, b) => a + (b - a) * p
                      const x = at(shell.from.x, shell.to.x), y = at(shell.from.y, shell.to.y)
                      const right = x + at(shell.from.width, shell.to.width), bottom = y + at(shell.from.height, shell.to.height)
                      test.check(x >= q.x && y >= q.y && right <= q.x + q.width && bottom <= q.y + q.height,
                                 "at " + i + "%: " + [x, y, right, bottom] + " outside " + [q.x, q.y, q.x + q.width, q.y + q.height])
                  }
                  test.check(past, "the bouncy spring passes its end")
              } }
        ]
    }
}
