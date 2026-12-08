import Testing
@testable import Lyrica

@Suite("LRC Parser Tests")
struct LRCParserTests {
    @Test("Parses standard and multi-timestamp LRC lines")
    func parsesStandardAndMultiTimestampLRC() {
        let lrc = """
        [ti:Test Song]
        [ar:Test Artist]
        [00:10.50]First line
        [00:15.00][00:28.00]Chorus line
        [00:22.25]Second line
        """

        let result = LRCParser.parse(lrc, trackDuration: 90)
        #expect(!result.hasWordTimings)
        #expect(result.lines.count == 4)

        #expect(result.lines[0].text == "First line")
        #expect(abs(result.lines[0].startTime - 10.50) < 0.01)

        #expect(result.lines[1].text == "Chorus line")
        #expect(abs(result.lines[1].startTime - 15.00) < 0.01)

        #expect(result.lines[2].text == "Second line")
        #expect(abs(result.lines[2].startTime - 22.25) < 0.01)

        #expect(result.lines[3].text == "Chorus line")
        #expect(abs(result.lines[3].startTime - 28.00) < 0.01)
    }

    @Test("Parses Enhanced LRC word-level timestamps")
    func parsesEnhancedLRCWordTimings() {
        let lrc = """
        [00:12.00]<00:12.10>Hello <00:12.60>world <00:13.20>today
        [00:15.00]Plain next line
        """

        let result = LRCParser.parse(lrc, trackDuration: 30)
        #expect(result.hasWordTimings)
        #expect(result.lines.count == 2)
        #expect(result.lines[0].text == "Hello world today")
        #expect(result.lines[0].words.count == 3)
        #expect(result.lines[0].words[0].text == "Hello")
        #expect(abs(result.lines[0].words[0].startTime - 12.10) < 0.01)
        #expect(result.lines[0].words[1].text == "world")
        #expect(abs(result.lines[0].words[1].startTime - 12.60) < 0.01)
        #expect(result.lines[0].words[2].text == "today")
        #expect(abs(result.lines[0].words[2].endTime - 15.00) < 0.01)
    }

    @Test("Injects instrumental break on long interlude")
    func injectsInstrumentalBreakOnLongInterlude() {
        let lrc = """
        [00:05.00]Opening verse
        [00:25.00]After solo
        """

        let result = LRCParser.parse(lrc, trackDuration: 40)
        #expect(result.lines.count == 3)
        #expect(!result.lines[0].isInstrumental)
        #expect(result.lines[1].isInstrumental)
        #expect(!result.lines[2].isInstrumental)
    }

    @Test("Drops blank LRC stanza dividers sharing timestamp with next lyric")
    func dropsBlankStanzaDividers() {
        let lrc = """
        [00:25.00]Line one
        [00:27.96]
        [00:27.96]Line two after blank divider
        """

        let result = LRCParser.parse(lrc, trackDuration: 60)
        #expect(result.lines.count == 2)
        #expect(result.lines[0].text == "Line one")
        #expect(result.lines[1].text == "Line two after blank divider")
        #expect(!result.lines[1].isInstrumental)
    }
}
