import LairCore
import Testing

struct SpeakableTests {
    @Test func linesWithNothingToSayAreSilent() {
        #expect(Speakable.text("---") == "")
        #expect(Speakable.text("…") == "")
        #expect(Speakable.text("* * *") == "")
        #expect(Speakable.text("Step 2.") == "Step 2.")
    }

    @Test func dropsMarkdownSymbols() {
        #expect(Speakable.text("**Bold** and `code` and _soft_.") == "Bold and code and soft.")
    }

    @Test func keepsLinkLabelsOnly() {
        #expect(Speakable.text("See [the docs](https://example.com).") == "See the docs.")
    }

    @Test func dropsBulletsAndHeadings() {
        #expect(Speakable.text("## Steps") == "Steps")
        #expect(Speakable.text("- first item") == "first item")
        #expect(Speakable.text("2. second item") == "second item")
    }

    @Test func leavesPlainSentencesAlone() {
        #expect(Speakable.text("It costs 3.5 euros, I think.") == "It costs 3.5 euros, I think.")
    }

    @Test func shortLowercaseNamesAreSpelledOut() {
        #expect(Speakable.name("omp") == "O M P")
        #expect(Speakable.name("Claude Code") == "Claude Code")
        #expect(Speakable.name("Nova") == "Nova")
        #expect(Speakable.name("zed2") == "zed2")
        // French names, accented or not, are handled the same way.
        #expect(Speakable.name("léa") == "L É A")
        #expect(Speakable.name("Édith") == "Édith")
    }

    @Test func gluedSentencesGetASpace() {
        #expect(Speakable.gap(after: "Have a good night.", before: "Nothing new.") == " ")
        #expect(Speakable.gap(after: "It costs 3.", before: "5 euros") == "")
        #expect(Speakable.gap(after: "Hello ", before: "World") == "")
        #expect(Speakable.gap(after: "", before: "Hi") == "")
    }

    @Test(arguments: [
        ("89 euros 99 au lieu de 1 250 euros.", "quatre-vingt-neuf euros quatre-vingt-dix-neuf au lieu de mille deux cent cinquante euros."),
        ("1\u{202F}000\u{202F}000 de mots, 15000 lignes", "un million de mots, quinze mille lignes"),
        ("La TS 51 51 ou TS5151", "La TS cinquante-et-un, cinquante-et-un ou TS cinq mille cent cinquante-et-un"),
        ("La version 0.8.0, en 5G", "La version zéro point huit point zéro, en cinq G"),
        ("3,05 et 3,5", "trois virgule zéro cinq et trois virgule cinq"),
        ("Le 06 12 34", "Le zéro six, douze, trente-quatre"),
        ("Le 06\u{202F}12\u{A0}34", "Le zéro six, douze, trente-quatre"),
        ("10–15 euros", "dix à quinze euros"),
        ("12-3", "douze - trois"),
        ("Le 2026-12-28", "Le deux mille vingt-six - douze - vingt-huit"),
        ("12345678901234567890", "un deux trois quatre cinq six sept huit neuf zéro un deux trois quatre cinq six sept huit neuf zéro"),
        ("999 999 999 999 999", "neuf cent quatre-vingt-dix-neuf billions neuf cent quatre-vingt-dix-neuf milliards neuf cent quatre-vingt-dix-neuf millions neuf cent quatre-vingt-dix-neuf mille neuf cent quatre-vingt-dix-neuf"),
        ("Rien à changer.", "Rien à changer."),
    ]) func writesNumbersOutInFrench(_ written: String, _ said: String) {
        #expect(Speakable.numbers(written, in: .french) == said)
    }

    @Test func leavesNumbersToTheEnglishVoice() {
        #expect(Speakable.numbers("TS5151 costs 89.99", in: .english) == "TS5151 costs 89.99")
    }
}
