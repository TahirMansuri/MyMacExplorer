// Moves the mouse for open-app.sh: click X Y | right X Y | double X Y | drag X Y X2 Y2
import CoreGraphics
import Foundation

let words = CommandLine.arguments
let numbers = words.dropFirst(2).compactMap(Double.init)
let start = CGPoint(x: numbers[0], y: numbers[1])
func send(_ type: CGEventType, _ point: CGPoint, _ button: CGMouseButton = .left, clicks: Int64 = 1) {
    let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: button)
    event?.setIntegerValueField(.mouseEventClickState, value: clicks)
    event?.post(tap: .cghidEventTap)
    usleep(60_000)
}
send(.mouseMoved, start)
switch words[1] {
case "right":
    send(.rightMouseDown, start, .right); send(.rightMouseUp, start, .right)
case "double":
    for clicks in 1...2 { send(.leftMouseDown, start, clicks: Int64(clicks)); send(.leftMouseUp, start, clicks: Int64(clicks)) }
case "drag":
    let end = CGPoint(x: numbers[2], y: numbers[3])
    send(.leftMouseDown, start); usleep(300_000)
    for step in 1...25 {
        let part = Double(step) / 25
        send(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * part, y: start.y + (end.y - start.y) * part))
    }
    usleep(600_000); send(.leftMouseUp, end)
default:
    send(.leftMouseDown, start); send(.leftMouseUp, start)
}
usleep(200_000)
