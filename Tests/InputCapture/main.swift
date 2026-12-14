import AppKit
import ApplicationServices
import TrackpadPrimeCore

/// Synthetic events are routed directly and never posted. No event tap,
/// Accessibility authorization, monitoring, or start/stop calls are used.
@MainActor
private final class InputCaptureTests {
    private var assertions = 0
    private var scenarios = 0
    private var scenario = ""

    private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        assertions += 1
        if !condition() {
            fputs("FAIL: \(scenario): \(message)\n", stderr)
            exit(1)
        }
    }

    private func check(_ name: String, _ body: (MouseInputCapture) -> Void) {
        scenario = name
        scenarios += 1
        let capture = MouseInputCapture()
        expect(!capture.isActive && capture.lastError == nil, "construction must not install a capture tap")
        body(capture)
        expect(!capture.isActive, "direct routing must not install or activate an event tap")
    }

    private func route(_ capture: MouseInputCapture, _ type: CGEventType,
                       button: CGMouseButton = .left, flags: CGEventFlags = []) -> Bool {
        guard let event = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown,
                                  mouseCursorPosition: .zero, mouseButton: button) else {
            fatalError("Could not allocate a synthetic mouse event")
        }
        event.type = type
        event.flags = flags
        event.setIntegerValueField(.mouseEventButtonNumber, value: Int64(button.rawValue))
        // True is the exact branch the production event-tap callback maps to nil.
        return capture.handle(type: type, event: event)
    }

    func run() {
        check("unconfigured routing forwards events without activating capture") { capture in
            expect(!route(capture, .leftMouseDown), "a click without an action callback must pass through")
            expect(capture.hasForwardedButtons && !capture.hasCapturedButtons, "forwarded button state must be recorded")
            expect(!route(capture, .leftMouseDragged), "an unclaimed drag must pass through")
            expect(!route(capture, .leftMouseUp), "an unclaimed release must pass through")
            expect(!route(capture, .scrollWheel), "scrolling without an active suppression callback must pass through")
            expect(!capture.hasForwardedButtons && !capture.hasCapturedButtons, "the paired release must clear button state")
        }

        check("accepted click stays paired after Fn release and pause") { capture in
            var enabled = true
            var actions = 0
            capture.onMouseDown = { modifiers in
                actions += 1
                return enabled && modifiers.fn
            }
            expect(route(capture, .leftMouseDown, flags: .maskSecondaryFn), "Fn-qualified click-down must be consumed")
            expect(capture.hasCapturedButtons, "accepted down must establish a captured pair")
            enabled = false
            expect(route(capture, .leftMouseDragged), "releasing Fn and pausing must not leak the drag")
            expect(route(capture, .leftMouseUp), "releasing Fn and pausing must not leak the paired up")
            expect(actions == 1, "drag and up must not invoke another action")
            expect(!capture.hasCapturedButtons, "accepted release must clear the capture pair")
            expect(!route(capture, .leftMouseDown), "the next click must use the current disabled state")
            expect(!route(capture, .leftMouseUp), "the next unclaimed click must keep its release")
            expect(actions == 2, "a new physical click must reevaluate action eligibility")
        }

        check("duplicate captured down invokes the action only once") { capture in
            var allowed = true
            var actions = 0
            capture.onMouseDown = { _ in actions += 1; return allowed }
            expect(route(capture, .leftMouseDown), "the first down must be captured")
            allowed = false
            expect(route(capture, .leftMouseDown), "a duplicate down must retain the original capture decision")
            expect(actions == 1, "a duplicate down must not repeat the shortcut")
            expect(route(capture, .leftMouseUp), "the paired up must still be captured")
            expect(!route(capture, .leftMouseUp), "an unmatched extra up must pass through")
            expect(!capture.hasCapturedButtons, "the captured button must be cleared exactly once")
        }

        check("forwarded click cannot become captured halfway through") { capture in
            var allowed = false
            var actions = 0
            capture.onMouseDown = { _ in actions += 1; return allowed }
            expect(!route(capture, .leftMouseDown), "an initially unclaimed down must pass through")
            allowed = true
            expect(!route(capture, .leftMouseDown), "a repeated down must preserve the forwarded decision")
            expect(!route(capture, .leftMouseDragged), "a forwarded drag must not be captured later")
            expect(!route(capture, .rightMouseDown, button: .right), "another button must not trigger a shortcut during a forwarded click")
            expect(actions == 1, "forwarded button state must suppress new action callbacks")
            expect(!route(capture, .rightMouseUp, button: .right), "the second forwarded button must keep its release")
            expect(!route(capture, .leftMouseUp), "the original forwarded button must keep its release")
            expect(!capture.hasForwardedButtons, "all forwarded buttons must clear after release")
            expect(route(capture, .leftMouseDown), "a new click after all releases may be captured")
            expect(actions == 2, "only the new independent click may trigger another callback")
            expect(route(capture, .leftMouseUp), "the newly captured click must consume its paired release")
        }

        let dragCases: [(CGEventType, CGEventType, CGEventType, CGMouseButton)] = [
            (.leftMouseDragged, .leftMouseDown, .leftMouseUp, .left),
            (.rightMouseDragged, .rightMouseDown, .rightMouseUp, .right),
            (.otherMouseDragged, .otherMouseDown, .otherMouseUp, .center)
        ]
        for (drag, down, up, button) in dragCases {
            check("an untracked drag preserves forwarding until release (button \(button.rawValue))") { capture in
                var actions = 0
                var scrollDecisions = 0
                capture.onMouseDown = { _ in actions += 1; return true }
                capture.shouldSuppressScroll = { scrollDecisions += 1; return true }
                expect(!route(capture, drag, button: button), "an unseen down means the drag already belongs to another app")
                expect(capture.hasForwardedButtons && !capture.hasCapturedButtons, "an untracked drag must establish forwarded button state")
                expect(!route(capture, down, button: button), "a later down for the held button cannot turn it into a shortcut")
                expect(actions == 0, "an existing drag must not invoke a shortcut callback")
                expect(!route(capture, .scrollWheel), "an existing drag must retain normal scroll interaction")
                expect(scrollDecisions == 0, "an existing drag must bypass scroll suppression decisions")
                let otherButton: CGMouseButton = button == .left ? .right : .left
                let otherDown: CGEventType = otherButton == .left ? .leftMouseDown : .rightMouseDown
                let otherUp: CGEventType = otherButton == .left ? .leftMouseUp : .rightMouseUp
                expect(!route(capture, otherDown, button: otherButton), "another button must not capture a shortcut during the old drag")
                expect(actions == 0, "the old drag must suppress new button action callbacks")
                expect(!route(capture, otherUp, button: otherButton), "the secondary forwarded button must retain its release")
                expect(!route(capture, up, button: button), "the original drag must retain its physical release")
                expect(!capture.hasForwardedButtons, "all original button state must clear after release")
                expect(route(capture, down, button: button), "a later independent click may be captured")
                expect(actions == 1, "only the later independent click may invoke the shortcut")
                expect(route(capture, up, button: button), "the later captured click must consume its paired release")
            }
        }

        check("right and left click pairs remain independent") { capture in
            var actions = 0
            capture.onMouseDown = { _ in actions += 1; return true }
            expect(route(capture, .rightMouseDown, button: .right), "a qualifying right click must be captured")
            expect(!route(capture, .leftMouseDragged), "capturing right must not consume an unrelated left drag")
            expect(!route(capture, .leftMouseUp), "an unrelated left release must pass through")
            expect(capture.hasCapturedButtons, "an unrelated release must not clear the captured right button")
            expect(route(capture, .leftMouseDown), "a separate eligible left button must get its own capture pair")
            expect(actions == 2, "each distinct qualifying button-down invokes one callback")
            expect(route(capture, .rightMouseDragged, button: .right), "right drag must retain the right capture decision")
            expect(route(capture, .rightMouseUp, button: .right), "right release must be captured")
            expect(capture.hasCapturedButtons, "releasing right must preserve the pending captured left button")
            expect(route(capture, .leftMouseUp), "left release must be captured independently")
            expect(!capture.hasCapturedButtons, "both captured pairs must clear after their own releases")
        }

        check("scroll suppression follows the active control state") { capture in
            var active = false
            var decisions = 0
            var actions = 0
            capture.shouldSuppressScroll = { decisions += 1; return active }
            capture.onMouseDown = { _ in actions += 1; return true }
            expect(!route(capture, .scrollWheel), "scroll must pass while edge controls are inactive")
            active = true
            expect(route(capture, .scrollWheel), "scroll must be consumed while edge controls are active")
            active = false
            expect(!route(capture, .scrollWheel), "scroll must resume as soon as the active state ends")
            expect(decisions == 3 && actions == 0, "scroll must consult only its suppression callback")
            expect(!capture.hasCapturedButtons && !capture.hasForwardedButtons, "scroll must not create button state")
        }

        check("forwarded mouse buttons preserve ordinary scroll interactions") { capture in
            var decisions = 0
            capture.onMouseDown = { _ in false }
            capture.shouldSuppressScroll = { decisions += 1; return true }
            expect(!route(capture, .leftMouseDown), "the existing click must be forwarded")
            expect(!route(capture, .scrollWheel), "a forwarded click must keep its scroll interaction")
            expect(decisions == 0, "forwarded clicks must bypass the control's scroll suppression decision")
            expect(!route(capture, .leftMouseUp), "the forwarded click must retain its paired up")
            expect(route(capture, .scrollWheel), "control suppression may resume after the forwarded click ends")
            expect(decisions == 1, "suppression must be reevaluated after release")
        }

        for disabledType in [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput] {
            check("tap-disabled notification preserves accepted button pairing (\(disabledType.rawValue))") { capture in
                var allowed = true
                var actions = 0
                var failures: [String] = []
                capture.onMouseDown = { _ in actions += 1; return allowed }
                capture.onFailure = { message in failures.append(message); allowed = false }
                expect(route(capture, .leftMouseDown), "the initial click must be captured")
                expect(!route(capture, disabledType), "the disabled notification itself must not be captured")
                expect(failures.count == 1 && !failures[0].isEmpty, "the notification must report one descriptive failure")
                expect(capture.lastError == failures.first, "the failure status and callback must agree")
                expect(actions == 1, "a tap-disabled notification must not invoke a click action")
                expect(capture.hasCapturedButtons, "reporting failure must preserve the pending captured pair")
                expect(route(capture, .leftMouseDragged), "the pending drag must remain consumed after failure")
                expect(route(capture, .leftMouseUp), "the accepted up must remain consumed after the failure callback")
                expect(!capture.hasCapturedButtons, "the pending pair must clear on its actual release")
                expect(!route(capture, .leftMouseDown), "a later click must use the failure callback's disabled state")
                expect(!route(capture, .leftMouseUp), "the later forwarded click must retain its release")
            }
        }

        check("a forwarded click whose release was missed is released from hardware state") { capture in
            capture.onMouseDown = { _ in false }
            expect(!route(capture, .leftMouseDown), "the click must be forwarded")
            expect(capture.hasForwardedButtons, "the forwarded click must be tracked until its release")
            capture.releaseStaleButtons()
            expect(!capture.hasForwardedButtons, "a button that is not physically down must stop blocking gestures")
            expect(!route(capture, .leftMouseUp), "a late release must still be forwarded")
        }

        check("a captured click whose release was missed cannot swallow the next click") { capture in
            var capture1 = true
            capture.onMouseDown = { _ in capture1 }
            expect(route(capture, .leftMouseDown), "the shortcut click must be captured")
            capture.releaseStaleButtons()
            expect(!capture.hasCapturedButtons, "a captured button that is not physically down must be released")
            capture1 = false
            expect(!route(capture, .leftMouseDown), "the next ordinary click must reach the app")
            expect(!route(capture, .leftMouseUp), "its release must reach the app too")
        }

        check("Fn Option and Shift flags reach the action callback exactly") { capture in
            let cases: [(CGEventFlags, [Bool])] = [
                ([], [false, false, false]),
                (.maskSecondaryFn, [false, false, true]),
                (.maskAlternate, [true, false, false]),
                (.maskShift, [false, true, false]),
                ([.maskAlternate, .maskSecondaryFn], [true, false, true]),
                ([.maskAlternate, .maskShift, .maskSecondaryFn], [true, true, true]),
                ([.maskCommand, .maskControl], [false, false, false])
            ]
            var observed: [[Bool]] = []
            capture.onMouseDown = { modifiers in
                observed.append([modifiers.option, modifiers.shift, modifiers.fn])
                return false
            }
            for (flags, expected) in cases {
                expect(!route(capture, .leftMouseDown, flags: flags), "the observer callback must leave this click forwarded")
                expect(observed.last == expected, "only the matching Option/Shift/Fn bits may be set")
                expect(!route(capture, .leftMouseUp), "each observed click must finish its forwarded pair")
            }
            expect(observed.count == cases.count, "each independent click must deliver exactly one modifier snapshot")
        }

        check("other mouse buttons use the same eligibility callback") { capture in
            var actions = 0
            capture.onMouseDown = { _ in actions += 1; return true }
            expect(route(capture, .otherMouseDown, button: .center), "the current callback contract also covers the center button")
            expect(route(capture, .otherMouseDragged, button: .center), "the accepted center drag must stay paired")
            expect(route(capture, .otherMouseUp, button: .center), "the accepted center release must stay paired")
            expect(actions == 1 && !capture.hasCapturedButtons, "other-button routing must invoke once and clear its pair")
        }

        check("unhandled event types do not invoke callbacks or alter button pairing") { capture in
            var actions = 0
            var scrollDecisions = 0
            var failures = 0
            capture.onMouseDown = { _ in actions += 1; return true }
            capture.shouldSuppressScroll = { scrollDecisions += 1; return true }
            capture.onFailure = { _ in failures += 1 }
            expect(route(capture, .leftMouseDown), "the initial click must be captured")
            for type in [CGEventType.mouseMoved, .flagsChanged, .keyDown, .keyUp] {
                expect(!route(capture, type), "events outside the routing contract must pass through")
            }
            expect(actions == 1 && scrollDecisions == 0 && failures == 0, "unhandled events must not call any handler")
            expect(capture.hasCapturedButtons, "unhandled events must preserve the accepted click pair")
            expect(route(capture, .leftMouseUp), "the accepted release must still be consumed")
        }

        print("Passed \(scenarios) input-capture scenarios (\(assertions) assertions; synthetic events, no event tap or posted input).")
    }
}

MainActor.assumeIsolated { InputCaptureTests().run() }
