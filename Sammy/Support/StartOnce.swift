import SwiftUI

extension View {
    /// Starts a page's first read when it shows, in a task the page doesn't own. A `.task` would
    /// be cancelled as soon as you click another section, which stops commands and walks halfway
    /// and can leave an empty result marked as read. The model's own "already reading" check keeps
    /// coming back from starting a second read.
    func startOnce(unless done: Bool, _ work: @escaping @MainActor () async -> Void) -> some View {
        task {
            guard !done else { return }
            Task { await work() }
        }
    }
}
