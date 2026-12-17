import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs. Gmail while Hyperbox's own Google sign-in is off (until Google's
// security review ends): the chooser's Gmail button, a typed gmail.com address and the own app's
// Back all lead to the app password page, with its notice and the own app as the only link, and
// no page offers the Google sign-in. The save ends on "Gmail is connected" with no calendar
// sign-in. In an import, a Google account opens the app password page as its first page: no Back,
// Esc does nothing, Skip goes on.
Item {
    id: test
    readonly property bool busy: driver.busy

    function check(ok, what) {
        if (!ok) console.error("FAIL: " + what)
    }
    function click(item) {
        check(item && item.visible && item.enabled, "clickable: " + (item ? item.text : "null"))
        if (item) events.mouseClick(item, item.width / 2, item.height / 2, Qt.LeftButton, Qt.NoModifier, -1)
    }
    function type(text) {
        for (const c of text) events.keyClickChar(c, Qt.NoModifier, -1)
    }
    function gmailFound(address) {
        return JSON.stringify({
            address: address, duplicate: false, known: "gmail", name: "Gmail", source: "preset", from: "profile",
            verified: true, calendar: false, calendar_host: null, profile: "google", fallback_user: null,
            help: { app_password: null, settings: null, plans: null },
            settings: { imap: { host: "imap.gmail.com", port: 993, security: "tls" }, smtp: { host: "smtp.gmail.com", port: 465, security: "tls" },
                        user: address, sent_copy: false }
        })
    }
    function linkKeys() { return flow.shownLinks.map(l => l.key).join(",") }

    readonly property var importFlow: importLoader.item
    function google(address) {
        return { address: address, name: "", label: "", kind: "google", sign_in: "oauth", needs_check: false, check: "", added: false,
            found: { address: address, profile: "google", from: "profile", verified: true,
                     settings: { imap: { host: "imap.gmail.com", port: 993, security: "tls" }, smtp: { host: "smtp.gmail.com", port: 465, security: "tls" },
                                 user: address, sent_copy: false } } }
    }

    TestEvent { id: events }

    AddAccount {
        id: flow
        anchors.fill: parent
        visible: !importLoader.active
        firstRun: false
        openUrl: url => {}
    }
    // A second setup for the import, made after the first one is done.
    Loader {
        id: importLoader
        anchors.fill: parent
        active: false
        sourceComponent: AddAccount { firstRun: false; openUrl: url => {} }
    }

    StepDriver {
        id: driver
        timeout: 3000
        steps: [
            { what: "the chooser offers Gmail, with why in its tooltip", until: () => flow.settled && flow.step === "welcome",
              then: () => {
                  check(!flow.googleSignIn && flow.refusedBy === "limit", "the sign-in is off by default")
                  check(flow.googleButton.text === "Continue with Gmail" && flow.googleButton.icon.name === "google", "the Gmail button, got " + flow.googleButton.text)
                  check(flow.googleButton.tooltip.includes("app password"), "the tooltip, got " + flow.googleButton.tooltip)
                  click(flow.googleButton)
              } },
            { what: "Gmail opens the app password page, not the Google sign-in", until: () => flow.settled && flow.step === "gmailPassword" && flow.addressField.input.activeFocus,
              then: () => {
                  check(flow.sceneTitle.text === "Sign in with an app password", "the title, got " + flow.sceneTitle.text)
                  check(flow.signInOffBanner.visible && flow.signInOffBanner.text.includes("review of Hyperbox"), "the notice")
                  check(flow.quietLinks.visible && test.linkKeys() === "ownapp", "only the own app link, got " + test.linkKeys())
                  check(flow.backButton.text === "Back", "Back")
                  click(flow.quietLinks.link("ownapp"))
              } },
            { what: "the own app page", until: () => flow.settled && flow.step === "ownApp",
              then: () => click(flow.backButton) },
            { what: "Back from the own app: the app password page again", until: () => flow.settled && flow.step === "gmailPassword",
              then: () => click(flow.noPasswordPageButton) },
            { what: "no App passwords page: the own app, never the Google sign-in", until: () => flow.settled && flow.step === "gmailHelp",
              then: () => {
                  check(test.linkKeys() === "ownapp" && flow.gmailHelpCard.text.includes("use your own Google app"), "the own app, got " + test.linkKeys())
                  click(flow.backButton)
              } },
            { what: "Back: the app password page", until: () => flow.settled && flow.step === "gmailPassword",
              then: () => click(flow.backButton) },
            { what: "Back from the app password: the chooser", until: () => flow.settled && flow.step === "welcome",
              then: () => click(flow.otherButton) },
            { what: "Other provider: the address", until: () => flow.settled && flow.step === "address" && flow.addressField.input.activeFocus,
              then: () => {
                  type("you@gmail.com")
                  AccountSetup.found(test.gmailFound("you@gmail.com"))
              } },
            { what: "a gmail.com address opens the app password page with the address", until: () => flow.settled && flow.step === "gmailPassword",
              then: () => {
                  check(flow.gmailFrom === "address" && flow.address === "you@gmail.com", "the address is kept, got " + flow.address)
                  check(flow.signInOffBanner.visible, "the notice")
                  // The app password worked: the account is saved.
                  flow.checkStep = "gmailPassword"
                  AccountSetup.saved(JSON.stringify({ ok: true, id: 7, name: "you@gmail.com", tone: 1 }))
              } },
            { what: "Gmail is connected, with no calendar sign-in", until: () => flow.settled && flow.step === "gmailCalendar",
              then: () => {
                  check(flow.sceneTitle.text === "Gmail is connected" && flow.primaryButton.text === "Go to your mail", "the words, got " + flow.sceneTitle.text)
                  check(!flow.secondaryButton.visible, "no Not now")
                  check(flow.calendarSteps.steps[2].detail.startsWith("The calendar needs the Google sign-in."), "the calendar waits for the review")
                  importLoader.active = true
              } },
            { what: "the import's chooser", until: () => importFlow && importFlow.settled && importFlow.step === "welcome",
              then: () => {
                  importFlow.mailApps = [{ app: "thunderbird", name: "Thunderbird", profile_name: "", accounts: [test.google("w@example.net"), test.google("x@example.net")] }]
              } },
            { what: "the import card", until: () => importFlow.settled && importFlow.importCard.visible,
              then: () => click(importFlow.importCard.headButton) },
            { what: "the import's choices", until: () => importFlow.settled && importFlow.step === "importChoose",
              then: () => click(importFlow.primaryButton) },
            { what: "a Google account opens the app password page, with its address",
              until: () => importFlow.settled && importFlow.step === "gmailPassword" && importFlow.importIndex === 0,
              then: () => {
                  check(importFlow.address === "w@example.net" && importFlow.settings().imap.host === "imap.gmail.com", "the account's address and servers")
                  check(!importFlow.backButton.visible && importFlow.importSkipButton.visible, "no Back, Skip")
                  check(importFlow.signInOffBanner.visible, "the notice")
                  events.keyClick(Qt.Key_Escape, Qt.NoModifier, -1)
                  check(importFlow.step === "gmailPassword" && importFlow.importIndex === 0, "Esc does nothing")
                  click(importFlow.importSkipButton)
              } },
            { what: "Skip: the next Google account on its app password page",
              until: () => importFlow.settled && importFlow.step === "gmailPassword" && importFlow.importIndex === 1,
              then: () => check(importFlow.address === "x@example.net", "the next address, got " + importFlow.address) }
        ]
    }
}
