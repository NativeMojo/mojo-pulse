import Foundation

/// The part of AI activity that can become an alert.
struct AISignal: Sendable, Equatable { var oddities: [AIOddity] = [] }

/// One alert per AI and new address it sends a lot to. "Allow" on the AI page ends it for good.
@MainActor final class AIDetector: MultiDetector {
    let id = "ai.activity"
    nonisolated static func signature(place: String, ai: String) -> String { "ai:place:\(ai):\(place)" }
    nonisolated static func signature(tool: String, ai: String) -> String { "ai:tool:\(ai):\(tool)" }
    func evaluateAll(signals: Signals) -> [Incident] {
        signals.ai.oddities.map { o in
            // In steps of 50 MB, so a steady upload doesn't rewrite the alert every second.
            let sent = o.sent / AIFacts.lotSent * AIFacts.lotSent
            return Incident(category: .security, severity: .watch, detectorID: id, templateKey: "ai.newPlace",
                            context: ["name": o.speaker, "program": o.via ?? o.speaker, "place": o.place, "sent": AIFacts.size(sent)],
                            signature: Self.signature(place: o.place, ai: o.ai), startedAt: signals.timestamp, reopenWindow: 3600)
        }
    }
}
