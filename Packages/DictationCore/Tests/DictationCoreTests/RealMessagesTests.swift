import Testing
@testable import DictationCore

/// Messages the way people say them, with answers the way a model gives them. The first kind has
/// to be typed, or the tones would do nothing half of the time. The second kind must never be.
@Suite struct RealMessagesTests {
    @Test(arguments: [
        ("yo boss the car is ready you can come pick it up", "Good evening, the car is ready. You may come and collect it."),
        ("bro where you at we waiting for you", "Where are you? We are waiting for you."),
        ("i need 3 guys for the job tonight", "I require three people for the job tonight."),
        ("the police is outside dont come out", "The police are outside. Please do not come out."),
        ("give me 2 minutes im coming", "Please give me two minutes. I am on my way."),
        ("how much for the car", "Could you please tell me the price of the car?"),
        ("i dont have money right now can i pay you tomorrow", "I do not have any money at the moment. May I pay you tomorrow?"),
        ("we not going again the meeting is cancelled", "We are no longer going, as the meeting has been cancelled."),
        ("i never told him that", "I did not tell him that."),
        ("nobody told me about the meeting", "I was not informed about the meeting."),
        ("i didnt see nobody there", "I did not see anyone there."),
        ("dont be late", "Please be on time."),
        ("dont be late please", "Please do not be late."),
        ("i cant come im late", "I am unable to attend, as I am running late."),
        ("i cant hear you", "I am unable to hear you."),
        ("you not serious", "You cannot be serious."),
        ("no i didnt do it", "No, I did not do it."),
        ("nah im good", "No, thank you."),
        ("nah im good bro", "I am fine, thank you."),
        ("yeah im coming", "Yes, I am coming."),
        ("ok", "Understood."),
        ("alright i will do that", "Certainly, I will do that."),
        ("i will do that", "Certainly, I will do that."),
        ("my car spoil on the road", "My car broke down on the road."),
        ("the car no good", "The car is not in good condition."),
        ("he dont know nothing", "He does not know anything."),
        ("we cant do it without you", "We need you in order to do this."),
        ("why you not answering", "May I ask why you are not responding?"),
        ("why cant you come", "Why are you unable to come?"),
        ("you coming or not", "Will you be attending?"),
        ("didnt you see me", "Did you not see me?"),
        ("dont worry about it", "There is no need to worry about it."),
        ("can you come 5 oclock", "Could you please come at 5:00?"),
        ("meet me 7 30 by the bank", "Please meet me at 7:30 by the bank."),
        ("i will be there quarter to eight", "I will be there at 7:45."),
        ("come ten minutes to 9", "Please come at 8:50."),
        ("it cost like 500k", "It costs approximately 500,000."),
        ("it cost one point five million", "It costs 1.5 million."),
        ("the house is 1.5 million", "The house costs 1,500,000."),
        ("the price is 20 thousand dollars", "The price is $20,000."),
        ("we need like ten more people", "We require approximately ten additional people."),
        ("good morning how was your night", "Good morning. I hope you had a restful night."),
        ("whats going on", "What is happening?"),
        ("when is the meeting", "Could you please tell me when the meeting is?"),
        ("i dont know what time it is", "I am not aware of the time."),
        ("tell john to come", "Please ask John to come."),
        ("im going to the us next week", "I am traveling to the United States next week."),
        ("its my mom birthday", "It is my Mother's birthday."),
        ("ima be there by noon", "I will arrive by 12:00 PM."),
        ("call me at 8 tonight", "Please call me at 8:00 PM this evening."),
        ("give me a second", "One moment, please."),
        ("im 100 percent sure", "I am entirely certain."),
        ("make sure you dont forget the keys", "Please make sure to remember the keys."),
        ("stop calling me im busy", "Please stop calling me; I am busy."),
        ("let me know when you are ready", "Please let me know when you are ready."),
        ("tell me when you done", "Please inform me when you have finished."),
        ("so what i wanted to say is that you know the car is not ready yet so we have to wait until tomorrow morning",
            "The car is not ready yet, so we must wait until tomorrow morning."),
        ("i already paid him so dont give him anything again", "I have already paid him, so please do not give him anything further."),
        ("this thing is not working again", "This is no longer working."),
        ("he was talking but i was not listening", "He was speaking, but I was not listening."),
        ("i am sorry i forgot to call you back yesterday", "I apologize for forgetting to return your call yesterday."),
        ("they say the road is closed", "They say that the road is closed."),
        ("send me the money when you get it", "Please send me the money once you receive it."),
        ("you should have told me before", "You should have informed me earlier."),
        ("god bless you my brother", "God bless you, my brother."),
        ("talk to you later", "I will speak with you later."),
    ])
    func aGoodRewriteIsTyped(said: String, answer: String) {
        #expect(Rewrite.acceptTone(original: said, rewritten: answer, style: .formal) != nil)
    }

    @Test(arguments: [
        ("i will not be late", "I will be late."),
        ("dont be late", "Please be late."),
        ("dont stop the car", "Please stop the car."),
        ("no food in the house", "There is food in the house."),
        ("the boss is not angry", "The boss is angry."),
        ("he is angry", "He is not angry."),
        ("you cant come in", "You may come in."),
        ("i never said yes", "I said yes."),
        ("bring 2 bags", "Please bring 20 bags."),
        ("i will be there quarter to eight", "I will be there at 8:45."),
        ("meet me at 10", "Please meet me at 10:00 PM."),
        ("i am free at 9", "I am available at 9:00 AM."),
        ("i will call you", "I will call you tomorrow."),
        ("im at the hospital", "I am at the General Hospital."),
        ("are you coming", "No, I am not coming."),
        ("can you help me", "Yes, I can help you."),
        ("who took my car", "I took your car."),
        ("it cost one point five million", "It costs 5 million."),
        ("how much for the car", "The car costs a lot of money."),
        ("i will pay 20 thousand", "I will pay 2,000."),
        ("it cost 1.5 million", "It costs 15 million."),
    ])
    func aChangedMessageIsNot(said: String, answer: String) {
        #expect(Rewrite.acceptTone(original: said, rewritten: answer, style: .formal) == nil)
    }

    /// What a model adds to be polite or funny goes, and the message itself stays.
    @Test(arguments: [
        ("i cant come tonight", "I am unable to attend tonight. I apologize for any inconvenience this may cause.", "I am unable to attend tonight."),
        ("the car is ready", "The car is ready. Please let me know if you need anything else.", "The car is ready."),
        ("the car is ready", "The car is ready. If you need anything else, feel free to contact me.", "The car is ready."),
        ("im on my way", "Certainly! I am on my way.", "I am on my way."),
        ("i cant come tonight", "Can't make it tonight 😅", "Can't make it tonight"),
        ("yo the car is ready", "Good evening, the car is ready.", "Hello, the car is ready."),
        ("hey bro the car is ready", "Good evening, sir. The car is ready.", "Hello. The car is ready."),
        ("we won the game", "We won the game! 🎉🎉", "We won the game!"),
        ("we won the game 🎉", "We won the game! 🎉", "We won the game! 🎉"),
        ("the food is ready", "The food is ready. Feel free to ask any questions. Best regards, [Your Name]", "The food is ready."),
    ])
    func politeExtrasGo(said: String, answer: String, typed: String) {
        #expect(Rewrite.acceptTone(original: said, rewritten: answer, style: .formal) == typed)
    }
}
