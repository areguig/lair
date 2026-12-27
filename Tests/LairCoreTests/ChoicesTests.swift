import LairCore
import Testing

@Suite struct ChoicesTests {
    private let colors = ["Red", "Green", "Blue"]

    @Test func anAnswerPicksTheChoiceItNames() {
        #expect(Choices.pick("blue", from: colors, language: .english) == "Blue")
        #expect(Choices.pick("Let's go with green, please.", from: colors, language: .english) == "Green")
        #expect(Choices.pick("Before tax", from: ["Before tax", "After tax"], language: .english) == "Before tax")
        #expect(Choices.pick("I think after tax is right", from: ["Before tax", "After tax"], language: .english) == "After tax")
    }

    @Test func orTheOneItsNumberPointsAt() {
        #expect(Choices.pick("the second one", from: colors, language: .english) == "Green")
        #expect(Choices.pick("3", from: colors, language: .english) == "Blue")
        #expect(Choices.pick("Option one.", from: colors, language: .english) == "Red")
    }

    /// "the blue one" names blue; its "one" isn't the first choice.
    @Test func aNameWinsOverANumber() {
        #expect(Choices.pick("the blue one", from: colors, language: .english) == "Blue")
    }

    @Test func anythingElseGoesToTheAgentAsSaid() {
        #expect(Choices.pick("purple", from: colors, language: .english) == nil)
        #expect(Choices.pick("red or blue, I can't decide", from: colors, language: .english) == nil)
        #expect(Choices.pick("the fifth", from: colors, language: .english) == nil)
        #expect(Choices.pick("", from: colors, language: .english) == nil)
        #expect(Choices.pick("blue", from: [], language: .english) == nil)
    }

    @Test func theChoicesAreSaidWhenTheQuestionDoesntNameThem() {
        #expect(Choices.spoken(colors, after: "Which colour should the subtitle be?", language: .english) == "Red, Green or Blue.")
        #expect(Choices.spoken(colors, after: "Red, green or blue for the subtitle?", language: .english) == nil)
        #expect(Choices.spoken(["Yes"], after: "Ship it?", language: .english) == nil)
    }

    @Test func inFrenchAnAnswerPicksByNumberOrName() {
        let couleurs = ["Rouge", "Vert", "Bleu"]
        #expect(Choices.pick("la deux", from: couleurs, language: .french) == "Vert")
        #expect(Choices.pick("Le deuxième", from: couleurs, language: .french) == "Vert")
        #expect(Choices.pick("Deux.", from: couleurs, language: .french) == "Vert")
        #expect(Choices.pick("la première", from: couleurs, language: .french) == "Rouge")
        #expect(Choices.pick("3", from: couleurs, language: .french) == "Bleu")
        #expect(Choices.pick("Je prends le troisième", from: couleurs, language: .french) == "Bleu")
        #expect(Choices.pick("Plutôt le bleu", from: couleurs, language: .french) == "Bleu")
        #expect(Choices.pick("Avant impôts", from: ["Avant impôts", "Après impôts"], language: .french) == "Avant impôts")
    }

    @Test func inFrenchAnythingElseGoesToTheAgentAsSaid() {
        let couleurs = ["Rouge", "Vert", "Bleu"]
        #expect(Choices.pick("les deux", from: couleurs, language: .french) == nil)
        #expect(Choices.pick("un truc violet", from: couleurs, language: .french) == nil)
        #expect(Choices.pick("la cinquième", from: couleurs, language: .french) == nil)
        #expect(Choices.pick("one", from: couleurs, language: .french) == nil)
    }

    @Test func frenchChoicesAreSaidWithOu() {
        let couleurs = ["Rouge", "Vert", "Bleu"]
        #expect(Choices.spoken(couleurs, after: "Quelle couleur pour le sous-titre ?", language: .french) == "Rouge, Vert ou Bleu.")
        #expect(Choices.spoken(couleurs, after: "Rouge, vert ou bleu ?", language: .french) == nil)
    }

    /// Talking about the choices, or about something with a number in it, isn't picking one.
    @Test(arguments: [
        ("I see three choices", .english), ("I can see the first one but not the quote", .english), ("Wait a second", .english),
        ("One second, please", .english), ("Just a second", .english), ("I'd like that one", .english),
        ("Is the second one better?", .english), ("Is the second one better", .english), ("Is it the second one", .english),
        ("Would you pick the second one", .english), ("Would you go with green", .english), ("Is green better", .english),
        ("Blue?", .english), ("The first?", .english), ("Not the first", .english), ("The second one is not right", .english),
        ("est-ce que la deuxième est mieux", .french), ("La deuxième est mieux ?", .french), ("est-ce que c'est le vert", .french),
        ("tu prends la deuxième", .french), ("pas la première", .french),
        ("First, tell me what changed", .english), ("I don't want green", .english), ("Green is too bright for a title", .english),
        ("There are two problems", .english), ("How about both", .english), ("I like that one", .english),
        ("Oui, le tableau s'affiche, le code aussi, et en bas il y a trois boutons, mais l'image n'est pas là", .french),
        ("je vois trois choix", .french), ("attends une seconde", .french), ("je ne veux pas le vert", .french),
        ("la première est coupée", .french), ("d'abord la première", .french),
    ] as [(String, Language)])
    func talkingAboutThemPicksNone(_ said: String, _ language: Language) {
        let choices = language == .french ? ["Rouge", "Vert", "Bleu"] : colors
        #expect(Choices.pick(said, from: choices, language: language) == nil)
    }

    @Test(arguments: [
        ("Uh, I'd go with the second one, please", .english, 1), ("OK let's take number 3", .english, 2), ("Yes, green", .english, 1),
        ("I think blue is best", .english, 2), ("The red one", .english, 0), ("Number one", .english, 0),
        ("the first", .english, 0), ("Two, please.", .english, 1), ("The second one is better", .english, 1),
        ("I would like the first option", .english, 0), ("It's green", .english, 1), ("I'll take the third one, thanks", .english, 2),
        ("Euh ben plutôt la trois", .french, 2), ("Oui, le premier s'il te plaît", .french, 0), ("Je préfère l'option 2", .french, 1),
        ("On part sur le vert", .french, 1), ("On va prendre le vert, merci", .french, 1), ("C'est la deuxième", .french, 1),
        ("Le bleu, c'est mieux", .french, 2), ("Je vais prendre le premier choix", .french, 0),
    ] as [(String, Language, Int)])
    func aPickCanBeSaidManyWays(_ said: String, _ language: Language, _ index: Int) {
        let choices = language == .french ? ["Rouge", "Vert", "Bleu"] : colors
        #expect(Choices.pick(said, from: choices, language: language) == choices[index])
    }

    /// Clicked, or read out word for word.
    @Test func aChoiceThatIsAQuestionCanBePicked() {
        #expect(Choices.pick("Why not?", from: ["Why not?", "No"], language: .english) == "Why not?")
    }
}
