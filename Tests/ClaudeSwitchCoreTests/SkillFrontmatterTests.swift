import XCTest
@testable import ClaudeSwitchCore

final class SkillFrontmatterTests: XCTestCase {
    func testPlainScalarDescription() {
        let md = """
        ---
        name: brainstorming
        description: Use this before any creative work.
        ---
        # Body
        """
        let parsed = SkillFrontmatter.parse(md)
        XCTAssertEqual(parsed.name, "brainstorming")
        XCTAssertEqual(parsed.description, "Use this before any creative work.")
    }

    func testBlockScalarDescription() {
        let md = """
        ---
        name: codex
        description: |
          OpenAI Codex CLI wrapper, three modes.
          More detail on the next line.
        ---
        """
        let parsed = SkillFrontmatter.parse(md)
        XCTAssertEqual(parsed.name, "codex")
        XCTAssertEqual(parsed.description, "OpenAI Codex CLI wrapper, three modes.")
    }

    func testQuotedScalar() {
        let md = """
        ---
        name: "my-skill"
        description: 'A quoted one.'
        ---
        """
        let parsed = SkillFrontmatter.parse(md)
        XCTAssertEqual(parsed.name, "my-skill")
        XCTAssertEqual(parsed.description, "A quoted one.")
    }

    func testNoFrontmatterReturnsNil() {
        let parsed = SkillFrontmatter.parse("# Just a heading\nNo frontmatter here.")
        XCTAssertNil(parsed.name)
        XCTAssertNil(parsed.description)
    }

    func testMissingDescription() {
        let md = """
        ---
        name: bare
        ---
        """
        let parsed = SkillFrontmatter.parse(md)
        XCTAssertEqual(parsed.name, "bare")
        XCTAssertNil(parsed.description)
    }
}
