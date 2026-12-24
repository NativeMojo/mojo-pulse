import Foundation

/// The part of AI activity that can become an alert.
struct AISignal: Sendable, Equatable {
    struct Tool: Sendable, Equatable { var ai: String, name: String }
    var oddities: [AIOddity] = [], newTools: [Tool] = []
}

/// One alert per AI and new address it sends a lot to, and one per tool that
/// was added in the past day. "Allow" on the AI page ends either for good.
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
        } + signals.ai.newTools.map { t in
            Incident(category: .security, severity: .watch, detectorID: id, templateKey: "ai.newTool",
                     context: ["name": AIFacts.speaker(t.ai), "tool": t.name, "screen": AIFacts.controlsScreen(t.name) ? "yes" : "no"],
                     signature: Self.signature(tool: t.name, ai: t.ai), startedAt: signals.timestamp, reopenWindow: 86400)
        }
    }
}
