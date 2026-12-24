import SwiftUI

/// The message of a failed try. After too many tries it counts the wait down and
/// `blocked` stays true until the wait is over: nothing is tried again by itself.
struct ProblemText: View {
    let problem: UserMessage?
    @Binding var blocked: Bool
    @State private var now = Date()

    var body: some View {
        Group {
            if let text = problem?.text(at: now) {
                Text(text)
                    .font(.footnote)
                    .foregroundColor(Theme.error)
                    .multilineTextAlignment(.center)
            }
        }
        .task(id: problem?.until) {
            now = Date()
            while let problem, problem.secondsLeft(at: now) > 0 {
                blocked = true
                do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
                now = Date()
            }
            blocked = false
        }
    }
}
