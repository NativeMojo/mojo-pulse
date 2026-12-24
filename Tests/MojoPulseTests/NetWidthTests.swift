@testable import AIModel
import AppKit
import SwiftUI
import Testing
@testable import MojoPulse

/// The network pages are drawn for the width they measured last. That must not
/// stop them getting narrower when the window does.
@MainActor @Suite struct NetWidthTests {
    private func width(_ v: some View, in room: CGFloat) -> CGFloat {
        NSHostingController(rootView: ScrollView { v }).sizeThatFits(in: CGSize(width: room, height: 700)).width
    }

    @Test func stageShrinks() {
        let s = NetStage(flow: NetFlow.idle([NetSampleData.wifi], width: 902), book: NetBook(), picked: .constant(nil), moving: false) { _ in EmptyView() } over: { EmptyView() }
        #expect(width(s, in: 642) == 642); #expect(width(s, in: 902) == 902)
    }

    @Test func historyShrinks() {
        let net = NetMonitor(reader: nil, store: nil, settings: Settings(defaults: UserDefaults(suiteName: "net-\(UUID().uuidString)")!), defaults: nil), h = NetHistory.make([], span: NetSpan.make(.day, now: Date()), book: NetBook())
        let s = NetHistoryStage(h: h, net: net, width: 902, held: .constant(nil)).environmentObject(PulseRouter())
        #expect(width(s, in: 642) == 642)
    }

    @Test func labelsStayInTheRoom() {
        let s = CGSize(width: 88, height: 36), room: ClosedRange<CGFloat> = 6...354
        #expect(NetGlobeMath.label(s, at: CGPoint(x: 200, y: 100), right: true, in: room) == CGRect(x: 214, y: 82, width: 88, height: 36))
        #expect(NetGlobeMath.label(s, at: CGPoint(x: 72, y: 100), right: false, in: room) == CGRect(x: 28, y: 114, width: 88, height: 36))
        #expect(NetGlobeMath.label(s, at: CGPoint(x: 340, y: 100), right: true, in: room).maxX == 354)
    }
}
