// MUTATION-VERIFIED: killed 51/51 mutants on 2026-12-04 (ReplyLines.swift 14, ReplyMarkdown.swift 37); Muter killed 38, 11 it reported as survived fail these tests by hand, 2 were real and now have tests
@testable import RadarCore
import Testing

struct DecorationTests {
    struct WhenTheLineIsOnlyARule {
        @Test func `a box drawing rule is decoration`() {
            #expect(isDecoration("━━━━━━━━━━━━"))
        }

        @Test func `a markdown rule is decoration`() {
            #expect(isDecoration("---"))
        }

        @Test func `a spaced markdown rule is decoration`() {
            #expect(isDecoration("* * *"))
        }

        @Test func `an equals rule is decoration`() {
            #expect(isDecoration("=========="))
        }

        @Test func `two dashes are not a rule`() {
            #expect(!isDecoration("--"))
        }
    }

    struct WhenARuleWrapsALabel {
        @Test func `a label with a counter between rules is decoration`() {
            #expect(isDecoration("=== Step 2 of 5 ==="))
        }

        @Test func `a label after a rule is decoration`() {
            #expect(isDecoration("─── Notes"))
        }

        @Test func `a label before a rule is decoration`() {
            #expect(isDecoration("Notes ═══"))
        }

        @Test func `four label words are still decoration`() {
            #expect(isDecoration("=== one two three four ==="))
        }

        @Test func `five label words are prose`() {
            #expect(!isDecoration("=== Results: 12 passed, 0 failed ==="))
        }
    }

    struct WhenTheLineIsProse {
        @Test func `prose is not decoration`() {
            #expect(!isDecoration("Tests pass."))
        }

        @Test func `a dash bullet is not decoration`() {
            #expect(!isDecoration("- item"))
        }

        @Test func `a dash inside prose is not decoration`() {
            #expect(!isDecoration("Done --- three left to go"))
        }

        @Test func `a blank line is not decoration`() {
            #expect(!isDecoration("   "))
        }
    }

    @Test func `an em dash is a rule character`() {
        #expect(isRuleCharacter("\u{2014}"))
    }

    @Test func `the first box drawing character is a rule character`() {
        #expect(isRuleCharacter("\u{2500}"))
    }

    @Test func `the last box drawing character is a rule character`() {
        #expect(isRuleCharacter("\u{257F}"))
    }

    @Test func `the character after box drawing is not a rule character`() {
        #expect(!isRuleCharacter("\u{2580}"))
    }

    @Test func `the character before box drawing is not a rule character`() {
        #expect(!isRuleCharacter("\u{24FF}"))
    }

    @Test func `a letter is not a rule character`() {
        #expect(!isRuleCharacter("a"))
    }
}

struct PlainMarkdownTests {
    @Test func `drops bold`() {
        #expect(plainMarkdown("a **bold** word") == "a bold word")
    }

    @Test func `keeps strikethrough markers`() {
        #expect(plainMarkdown("~~use v1~~ use v2") == "~~use v1~~ use v2")
    }

    @Test func `drops bold before closing punctuation`() {
        #expect(plainMarkdown("**done**.") == "done.")
    }

    @Test func `drops emphasis in parentheses`() {
        #expect(plainMarkdown("(*aside*)") == "(aside)")
    }

    @Test func `keeps a dunder file name`() {
        #expect(plainMarkdown("edit __init__.py now") == "edit __init__.py now")
    }

    @Test func `keeps a glob`() {
        #expect(plainMarkdown("match src/**/*.ts here") == "match src/**/*.ts here")
    }

    @Test func `keeps a power operator`() {
        #expect(plainMarkdown("2 ** 10") == "2 ** 10")
    }

    @Test func `keeps a marker with text on both sides`() {
        #expect(plainMarkdown("**x**y") == "**x**y")
    }

    @Test func `keeps markers of different lengths unpaired`() {
        #expect(plainMarkdown("**x* y") == "**x* y")
    }

    @Test func `keeps markers of different kinds unpaired`() {
        #expect(plainMarkdown("*x_ y") == "*x_ y")
    }

    @Test func `keeps a marker that follows a letter`() {
        #expect(plainMarkdown("x*y* z") == "x*y* z")
    }

    @Test func `keeps a star followed by a space`() {
        #expect(plainMarkdown("* a*") == "* a*")
    }

    @Test func `keeps a triple marker`() {
        #expect(plainMarkdown("***x***") == "***x***")
    }

    @Test func `drops single star emphasis`() {
        #expect(plainMarkdown("an *odd* one") == "an odd one")
    }

    @Test func `drops emphasis at the end of a line`() {
        #expect(plainMarkdown("very *odd*") == "very odd")
    }

    @Test func `drops single underscore emphasis`() {
        #expect(plainMarkdown("_quiet_ please") == "quiet please")
    }

    @Test func `keeps underscores inside a word`() {
        #expect(plainMarkdown("snake_case_name") == "snake_case_name")
    }

    @Test func `keeps a star between spaces`() {
        #expect(plainMarkdown("2 * 3") == "2 * 3")
    }

    @Test func `keeps a tilde path`() {
        #expect(plainMarkdown("~/code") == "~/code")
    }

    @Test func `drops code ticks and keeps the code as written`() {
        #expect(plainMarkdown("run `make **all**` now") == "run make **all** now")
    }

    @Test func `reduces a link to its text`() {
        #expect(plainMarkdown("see [the docs](https://example.com/a_b) here") == "see the docs here")
    }

    @Test func `reduces an image to its alt text`() {
        #expect(plainMarkdown("![diagram](d.png)") == "diagram")
    }

    @Test func `keeps brackets that are not a link`() {
        #expect(plainMarkdown("[ ] todo and [x] done") == "[ ] todo and [x] done")
    }

    @Test func `keeps an unclosed bracket`() {
        #expect(plainMarkdown("a [b") == "a [b")
    }

    @Test func `keeps a bracket followed by an unclosed parenthesis`() {
        #expect(plainMarkdown("[a](b") == "[a](b")
    }

    @Test func `reduces the inner link of nested brackets`() {
        #expect(plainMarkdown("[a [b](c)") == "[a b")
    }

    @Test func `keeps text after a link`() {
        #expect(plainMarkdown("[a](b) and [c](d) end") == "a and c end")
    }

    @Test func `keeps a closing bracket that opened nothing`() {
        #expect(plainMarkdown("x](y)") == "x](y)")
    }

    @Test func `keeps a bang that is not an image`() {
        #expect(plainMarkdown("Done! [a](b)") == "Done! a")
    }
}

struct HeadingTests {
    @Test func `reads a heading`() {
        #expect(headingText("## Result") == "Result")
    }

    @Test func `reads an indented heading`() {
        #expect(headingText("  # Result") == "Result")
    }

    @Test func `reads the deepest heading`() {
        #expect(headingText("###### Six") == "Six")
    }

    @Test func `rejects seven hashes`() {
        #expect(headingText("####### Seven") == nil)
    }

    @Test func `rejects a hash without a space`() {
        #expect(headingText("#123 is open") == nil)
    }

    @Test func `rejects prose`() {
        #expect(headingText("Result") == nil)
    }
}

struct FenceTests {
    @Test func `backticks open a fence`() {
        #expect(isFence("```swift"))
    }

    @Test func `tildes open a fence`() {
        #expect(isFence("  ~~~"))
    }

    @Test func `inline code is not a fence`() {
        #expect(!isFence("`x`"))
    }
}
