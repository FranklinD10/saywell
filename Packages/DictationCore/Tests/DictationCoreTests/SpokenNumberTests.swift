import DictationCore
import Testing

@Suite struct SpokenNumberTests {
    @Test(arguments: [
        ("173", "173"), ("173.", "173"), ("1 7 3", "173"), ("1, 7, 3.", "173"), ("One seven three.", "173"), ("one seventy three", "173"),
        ("One seventy-three", "173"), ("one hundred and seventy three", "173"), ("Seventeen thirty", "1730"), ("twenty twenty-five", "2025"),
        ("twelve hundred", "1200"), ("two thousand five hundred and six", "2506"), ("twenty five thousand", "25000"), ("1,024", "1024"),
        ("oh oh seven", "007"), ("007", "007"), ("five zero", "50"), ("Player ID 173", "173"), ("ID number 17", "17"), ("1 to 3", "123"),
        ("for", "4"), ("won to three", "123"),
    ])
    func aSpokenIDBecomesDigits(heard: String, digits: String) {
        #expect(SpokenNumber.digits(in: heard, for: "player ID") == digits)
    }

    @Test func theUnitIsLeftOut() {
        #expect(SpokenNumber.digits(in: "Thirty minutes.", for: "minutes") == "30")
        #expect(SpokenNumber.digits(in: "1 minute", for: "minutes") == "1")
        #expect(SpokenNumber.digits(in: "one twenty", for: "minutes") == "120")
    }

    @Test(arguments: ["two to three", "2 to 3", "5-10", "5 – 10 minutes"])
    func aRangeOfMinutesIsNoNumber(heard: String) {
        #expect(SpokenNumber.digits(in: heard, for: "minutes") == nil)
    }

    @Test(arguments: ["17 for spam", "30 to 60", "1.5", "seventeen or eighteen", "hundred", "player ID", "", "and five"])
    func anythingElseStaysAsItWasSaid(heard: String) {
        #expect(SpokenNumber.digits(in: heard, for: "player ID") == nil)
    }
}
