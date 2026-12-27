import LairCore
import Testing

@Suite struct ChoicesTests {
    private let colors = ["Red", "Green", "Blue"]

    @Test func theChoicesAreSaidWhenTheQuestionDoesntNameThem() {
        #expect(Choices.spoken(colors, after: "Which colour should the subtitle be?", language: .english) == "Red, Green or Blue.")
        #expect(Choices.spoken(colors, after: "Red, green or blue for the subtitle?", language: .english) == nil)
        #expect(Choices.spoken(["Yes"], after: "Ship it?", language: .english) == nil)
    }

    @Test func frenchChoicesAreSaidWithOu() {
        let couleurs = ["Rouge", "Vert", "Bleu"]
        #expect(Choices.spoken(couleurs, after: "Quelle couleur pour le sous-titre ?", language: .french) == "Rouge, Vert ou Bleu.")
        #expect(Choices.spoken(couleurs, after: "Rouge, vert ou bleu ?", language: .french) == nil)
    }
}
