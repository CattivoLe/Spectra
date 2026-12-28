import SwiftUI

/// The way back up to the progress of what was started from further down the screen.
enum ScreenTop {
    /// The first row of a screen that goes up; exactly one row carries it.
    static let id = "screen-top"

    /// Something new to show at the top. `now` is nil when there is nothing.
    static func raises<Key: Equatable>(from seen: Key?, to now: Key?) -> Bool { now != nil && now != seen }
}

private struct RaisesTop<Key: Equatable>: ViewModifier {
    var key: Key?

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content.onChange(of: key) { seen, now in
                guard ScreenTop.raises(from: seen, to: now) else { return }
                Task {
                    // The row of the progress is put into the list first.
                    try? await Task.sleep(for: .milliseconds(50))
                    withAnimation { proxy.scrollTo(ScreenTop.id, anchor: .top) }
                }
            }
        }
    }
}

extension View {
    /// Goes up to the row with `ScreenTop.id` once for each new `key`. Give it only what a person starts:
    /// a scan that begins by itself must not take the list from under a reader.
    func raisesTop<Key: Equatable>(on key: Key?) -> some View { modifier(RaisesTop(key: key)) }
}
