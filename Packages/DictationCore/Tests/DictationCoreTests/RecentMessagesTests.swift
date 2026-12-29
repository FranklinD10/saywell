import Foundation
import Testing

@testable import DictationCore

@Suite struct RecentMessagesTests {
    @Test func theNewestComesFirstAndTheSameOneOnlyOnce() {
        var recents = RecentMessages()
        for text in ["I am looking into it.", "Thank you for waiting.", " I am looking into it.\n", "ok", "", "/list"] {
            recents.add(text, wasSent: true, at: .now)
        }
        #expect(recents.messages.map(\.text) == ["/list", "I am looking into it.", "Thank you for waiting."])
        let id = recents.messages[1].id
        recents.add("I am looking into it.", wasSent: false, at: .now)
        #expect(recents.messages[0].id == id && recents.messages[0].wasSent)
        recents.remove(id)
        #expect(recents.messages.map(\.text) == ["/list", "Thank you for waiting."])
        recents.clear()
        #expect(recents.messages.isEmpty)
    }

    @Test func theOldOnesGoAway() {
        var recents = RecentMessages()
        for number in 1...30 { recents.add("Message \(number)", wasSent: number % 2 == 0, at: .now) }
        #expect(recents.messages.count == RecentMessages.most)
        #expect(recents.messages.first?.text == "Message 30" && recents.messages.last?.text == "Message 11")
        #expect(recents.messages.map(\.wasSent).prefix(2) == [true, false])
    }
}
