import Testing

@testable import DictationCore

@Suite struct SecondEarTests {
    @Test func theCarefulEngineWins() {
        #expect(SecondEar.pick("Bring the car to the garage.", over: "bring the cat to the garbage") == "Bring the car to the garage.")
        // Fillers and false starts left out.
        #expect(SecondEar.pick("See you at seven.", over: "um see you at uh I mean see you at seven") == "See you at seven.")
        // The live words can be a little behind.
        #expect(SecondEar.pick("Hello, are you there?", over: "Hello") == "Hello, are you there?")
    }

    @Test func madeUpTextIsNotTyped() {
        #expect(SecondEar.pick("Thank you.", over: "") == "")
        #expect(SecondEar.pick(nil, over: "Hello there") == "Hello there")
        #expect(SecondEar.pick("  ", over: "Hello there") == "Hello there")
        let circles = Array(repeating: "the car", count: 40).joined(separator: " ")
        #expect(SecondEar.pick(circles, over: "Bring the car to the garage") == "Bring the car to the garage")
        let long = Array(repeating: "word", count: 30).joined(separator: " ")
        #expect(SecondEar.pick("Thank you.", over: long) == long)
    }

    @Test func onlyWithEnoughMemory() {
        #expect(SecondEar.fitsKeyboard(used: 45, left: 130))
        #expect(!SecondEar.fitsKeyboard(used: 40, left: 50))
        #expect(!SecondEar.fitsKeyboard(used: 120, left: 50))
    }

    @Test func waitsLongerForMore() {
        #expect(SecondEar.patience(for: 2) < 3)
        #expect(SecondEar.patience(for: 600) == 8)
    }
}
