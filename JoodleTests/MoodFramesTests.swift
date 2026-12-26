import Testing
@testable import Joodle

struct MoodFramesTests {
  @Test func theStripStartsClearThenRunsFromAwfulToGreat() {
    #expect(Mood.frames == [nil, .awful, .low, .okay, .good, .great])
    for (index, mood) in Mood.frames.enumerated() { #expect(Mood.frame(of: mood) == index) }
  }
}
