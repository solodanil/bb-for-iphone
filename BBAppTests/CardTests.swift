import Foundation
import Testing
@testable import BBApp

struct CardPartTests {
    @Test func cardsStandApartFromText() {
        let text = "Вот график:\n\n```ui\nCard(\"A\", [])\n```\n\nИ ещё:\n::ui{id=\"3tpg3f204b\"}\nВсё.\n```ui\nB\n```"
        #expect(AnswerPart.parts(of: text, thread: "t") == [
            .text("Вот график:"),
            .card(.fence(language: "ui", code: "Card(\"A\", [])", index: 0, status: .closed)),
            .text("И ещё:"),
            .card(.directive(name: "ui", attributes: ["id": "3tpg3f204b"], source: "::ui{id=\"3tpg3f204b\"}")),
            .text("Всё."),
            .card(.fence(language: "ui", code: "B", index: 1, status: .closed)),
        ])
    }

    @Test func codeKeepsWhatLooksLikeCard() {
        let text = "Пример:\n````md\n```ui\nCard()\n```\n::ui{id=\"3tpg3f204b\"}\n````\nи `::task{key=\"A-1\"}` в строке"
        #expect(AnswerPart.parts(of: text, thread: "t") == [.text(text)])
        #expect(AnswerPart.plainText(of: text, thread: "t") == text)
    }

    @Test func growingAnswer() {
        #expect(AnswerPart.parts(of: "Текст\n```ui\nCard(", thread: "t", isStreaming: true)
            == [.text("Текст"), .card(.fence(language: "ui", code: "Card(", index: 0, status: .streaming))])
        #expect(AnswerPart.parts(of: "```mermaid\ngraph LR\n```", thread: "t") == [.card(.fence(language: "mermaid", code: "graph LR", index: 0, status: .closed))])
        #expect(AnswerPart.parts(of: "```app\n<b>", thread: "t") == [.card(.fence(language: "app", code: "<b>", index: 0, status: .unclosed))])
        #expect(AnswerPart.parts(of: "Текст\n::ui{id=\"3t", thread: "t", isStreaming: true) == [.text("Текст")])
        #expect(AnswerPart.parts(of: "Текст\n::ui{id=\"3t", thread: "t") == [.text("Текст\n::ui{id=\"3t")])
    }

    @Test func otherDirectives() {
        #expect(AnswerPart.parts(of: "::task{key=\"APP-1\" title=\"Перемотка\"}\n::task{key=\"FW-2\"}\n::unknown{a=\"b\"}", thread: "t")
            == [.task(key: "APP-1", title: "Перемотка"), .task(key: "FW-2", title: nil), .text("::unknown{a=\"b\"}")])
        #expect(AnswerPart.parts(of: "::inline-vis{file=\"a.html\" height=\"300\"}", thread: "t")
            == [.card(.directive(name: "inline-vis", attributes: ["file": "a.html", "height": "300"], source: "::inline-vis{file=\"a.html\" height=\"300\"}"))])
    }

    @Test func copyLeavesCardsOut() {
        #expect(AnswerPart.plainText(of: "До\n```ui\nCard()\n```\nПосле ![Экран](/tmp/a.png)", thread: "t") == "До\n\nПосле ![Экран](/tmp/a.png)")
        #expect(AnswerPart.plainText(of: "::ui{id=\"3tpg3f204b\"}", thread: "t") == "")
    }
}

struct ChatLinkTests {
    private func markdown(_ text: String) -> String { ChatLinks.markdown(text, names: names) }
    private let names = ChatNames(
        thread: { ["thr_abc": "Ревью [PR]", "thr_a2b3c4d5e6": "Новые возможности iOS 27 для приложения"][$0] },
        project: { $0 == "proj_a2b3c4d5e6" ? "BB iPhone" : nil },
        task: { key in
            key == "BBI-21" ? TaskItem(["id": "t", "projectId": "p", "key": "BBI-21", "title": "Вопросы агентов и разрешения", "status": "in_review"]) : nil
        },
        pull: { $0.number == 6 ? PullSummary(title: "Очередь: «Сейчас» не выдаёт ошибку", state: .merged) : nil }
    )

    @Test func bareAddressesBecomeLinks() {
        #expect(markdown("Смотри https://a.ru/b_c?d=1. И (https://b.ru/x)") == "Смотри <https://a.ru/b_c?d=1>. И (<https://b.ru/x>)")
        #expect(markdown("https://ru.wikipedia.org/wiki/A_(b)") == "<https://ru.wikipedia.org/wiki/A_(b)>")
    }

    @Test func readyLinksAndCodeStay() {
        for text in ["[x](https://a.ru)", "[https://a.ru](https://a.ru)", "`https://a.ru`", "<https://a.ru>", "```\nhttps://a.ru\n@thread:thr_abc\n```", "[Вики](https://a.ru/A_(b))"] {
            #expect(markdown(text) == text)
        }
        #expect(markdown("```\nhttps://a.ru\n```\nhttps://b.ru") == "```\nhttps://a.ru\n```\n<https://b.ru>")
    }

    @Test func mentions() {
        #expect(markdown("Это @thread:thr_abc#msg=42.") == "Это [Ревью \\[PR\\]](bb-thread:thr_abc?msg=42).")
        #expect(markdown("@thread:thr_zzz") == "[тред](bb-thread:thr_zzz)")
    }

    @Test func everyWayToMention() {
        let title = "[Новые возможности iOS 27…](bb-thread:thr_a2b3c4d5e6)"
        for text in ["@thread:thr_a2b3c4d5e6", "@thr_a2b3c4d5e6", "thr_a2b3c4d5e6", "`thr_a2b3c4d5e6`", "`@thread:thr_a2b3c4d5e6`"] {
            #expect(markdown("Тред \(text), вот") == "Тред \(title), вот")
        }
        #expect(markdown("@thr_a2b3c4d5e6#msg=7") == "[Новые возможности iOS…](bb-thread:thr_a2b3c4d5e6?msg=7)")
        for text in ["@project:proj_a2b3c4d5e6", "@proj_a2b3c4d5e6"] { #expect(markdown("(\(text))") == "([BB iPhone](bb-project:proj_a2b3c4d5e6))") }
        #expect(markdown("@project:proj_zzz") == "[проект](bb-project:proj_zzz)")
    }

    /// Номер без приставки, о котором ничего не известно, и куски путей остаются текстом.
    @Test func looksLikeMention() {
        for text in ["thr_zzzzzzzzzz", "`thr_zzzzzzzzzz`", "/tmp/thr_a2b3c4d5e6/a.png", "thr_a2b3c4d5e6.png", "thr_a2b3c4d5e6-1", "xthr_a2b3c4d5e6",
                     "`cat thr_a2b3c4d5e6`", "me@thread:thr_abc", "proj_a2b3c4d5e6"] {
            #expect(markdown(text) == text)
        }
        #expect(markdown("Закончил thr_a2b3c4d5e6.").hasSuffix("(bb-thread:thr_a2b3c4d5e6)."))
    }

    @Test func tasks() {
        let task = "[BBI-21 Вопросы агентов и…](bb-task:BBI-21?status=in_review)"
        for text in ["BBI-21", "`BBI-21`", "::task{key=\"BBI-21\"}", "::task{title=\"А\" key=\"BBI-21\"}"] { #expect(markdown("Сделал \(text), вот") == "Сделал \(task), вот") }
        #expect(markdown("BBI-21\nи снова BBI-21.") == "\(task)\nи снова [BBI-21](bb-task:BBI-21?status=in_review).")
        for text in ["UTF-8", "GPT-5", "BBI-99", "feature/BBI-21", "BBI-21-fix", "BBI-210", "BBI-21.png", "```\nBBI-21\n```", "[x](https://a.ru/BBI-21)", "::task{key=\"BBI-99\"} там"] {
            #expect(markdown(text) == text)
        }
        #expect(ChatLinks.mentions(in: "BBI-21 и UTF-8") == [.task("BBI-21", nil), .task("UTF-8", nil)])
    }

    @Test func boardKnowsItsKeys() {
        let board = TaskBoard(projects: [:], tasks: ["tasks": [["id": "t", "projectId": "p", "key": "BBI-21", "title": "А"]]], meta: nil)
        #expect(board.knows(anyOf: ["UTF-8", "BBI-99"]))
        #expect(!board.knows(anyOf: ["UTF-8", "GPT-5"]))
    }

    @Test func pullRequests() {
        let address = "https://github.com/example/app/pull/6"
        let pull = "[#6 Очередь: «Сейчас» не…](bb-pull:example/app/6?state=merged)"
        #expect(markdown("Готово: \(address).") == "Готово: \(pull).")
        #expect(markdown("<\(address)>") == pull)
        #expect(markdown("https://github.com/a/b.c/pull/9") == "[b.c #9](bb-pull:a/b.c/9)")
        #expect(markdown(address + "/files") == "<\(address)/files>")
        #expect(markdown("[правка](\(address))") == "[правка](\(address))")
    }

    @Test func mentionsToLoad() {
        #expect(ChatLinks.mentions(in: "@thread:thr_abc и @thread:thr_abc\n```\nthr_a2b3c4d5e6\n```\nhttps://github.com/a/b/pull/9")
            == [.thread("thr_abc", message: nil), .pull(PullReference(repo: "a/b", number: 9), nil)])
        #expect(ChatLinks.mentions(in: "Без ссылок").isEmpty)
    }

    @Test func longNamesAreCutByWords() {
        #expect(ChatNames.short("Коротко", 10) == "Коротко")
        #expect(ChatNames.short("Новые возможности для\nприложения", 22) == "Новые возможности для…")
        #expect(ChatNames.short("Новые возможности, приложения", 20) == "Новые возможности…")
        #expect(ChatNames.short("Да электрокардиографически", 10) == "Да электр…")
    }

    @Test func mentionSurvivesLink() throws {
        let mentions: [Mention] = [.thread("thr_abc", message: nil), .thread("thr_abc", message: 0), .project("proj_personal"), .task("BBI-21", .inReview), .task("A1-2", nil),
                                   .pull(PullReference(repo: "a-b/c.d", number: 12), .draft), .pull(PullReference(repo: "a/b", number: 1), nil)]
        for mention in mentions { #expect(Mention(try #require(URL(string: mention.link))) == mention) }
        #expect(Mention(try #require(URL(string: "https://a.ru"))) == nil)
    }

    @Test func pullStates() {
        #expect(PullSummary(["title": "А", "state": "DRAFT"]) == PullSummary(title: "А", state: .draft))
        #expect(PullSummary(["title": "А", "state": "MERGED"])?.state.title == "слит")
        #expect(PullSummary(["title": "А", "state": "?"]) == nil)
    }

    @MainActor @Test func cacheForgetsOnlyWhatIsNotUsed() {
        var cache = RecentCache<Int>(limit: 3)
        cache["нужное"] = 0
        var kept: [Int?] = []
        for index in 1...20 {
            cache["\(index)"] = index
            kept.append(cache["нужное"])
        }
        #expect(kept.allSatisfy { $0 == 0 }, "к нему обращаются, значит, оно остаётся")
        let last = cache["20"], first = cache["1"]
        #expect(last == 20 && first == nil)
    }

    @MainActor @Test func markdownReadsThem() {
        let line = ChatMarkdown.inline(markdown("Это @thread:thr_abc и https://a.ru/b_c"))
        #expect(String(line.characters) == "Это Ревью [PR] и https://a.ru/b_c")
        #expect(line.runs.compactMap(\.link?.absoluteString) == ["bb-thread:thr_abc", "https://a.ru/b_c"])
    }

    @Test func plainMessage() {
        let line = ChatLinks.plain("**нет** https://a.ru, да", names: ChatNames())
        #expect(String(line.characters) == "**нет** https://a.ru, да")
        #expect(line.runs.compactMap(\.link?.absoluteString) == ["https://a.ru"])
    }

    /// Слишком высокий Text iOS не рисует, поэтому длинное сообщение делится на куски.
    @Test func longMessageIsSliced() {
        func slices(_ text: String, longest: Int = .max) -> [String] {
            AttributedString(text).slices(of: 60, longest: longest).map { String($0.characters) }
        }
        #expect(slices("") == [""])
        #expect(slices("Коротко\nи ясно") == ["Коротко\nи ясно"])
        let long = (1...40).map { "Строка \($0)" }.joined(separator: "\n\n") + "\n"
        let parts = slices(long)
        #expect(parts.count > 5)
        #expect(parts.joined(separator: "\n") == long)
        #expect(parts.allSatisfy { $0.last?.isNewline == false || $0 == parts.last })
        let paragraph = Array(repeating: "слово", count: 100).joined(separator: " ")
        #expect(slices(paragraph) == [paragraph])
        let words = slices(paragraph, longest: 90)
        #expect(words.joined(separator: " ") == paragraph)
        #expect(words.allSatisfy { $0.count <= 100 })
    }

    @Test func slicesKeepLinksWhole() {
        var link = AttributedString("название из нескольких слов")
        link.link = URL(string: "bb-thread:thr_abc")
        let parts = (AttributedString("Это ") + link + AttributedString(" и ещё текст")).slices(of: 10, longest: 10)
        #expect(parts.contains { $0.runs.contains { $0.link != nil && String($0.link!.absoluteString) == "bb-thread:thr_abc" } })
        #expect(parts.map { String($0.characters) }.contains { $0.contains("название из нескольких слов") })
    }

    @Test func destinations() throws {
        let server = URL(string: "https://me.getbb.app")
        func link(_ text: String, environment: String? = "env_1") throws -> ChatLink? {
            ChatLink(try #require(URL(string: text)), thread: "thr_1", environment: environment, server: server)
        }
        #expect(try link("bb-thread:thr_abc") == .thread("thr_abc", message: nil))
        #expect(try link("bb-thread:thr_abc?msg=42") == .thread("thr_abc", message: 42))
        #expect(try link("bb-project:proj_a") == .project("proj_a"))
        #expect(try link("bb-task:BBI-21?status=done") == .task("BBI-21"))
        #expect(try link("bb-pull:a/b/6?state=open") == .web(try #require(URL(string: "https://github.com/a/b/pull/6"))))
        #expect(try link("https://me.getbb.app/threads/thr_abc#msg=42") == .thread("thr_abc", message: 42))
        #expect(try link("https://me.getbb.app/projects/p/threads/thr_abc") == .thread("thr_abc", message: nil))
        #expect(try link("/projects/p/threads/thr_abc") == .thread("thr_abc", message: nil))
        #expect(try link("https://a.ru/threads/thr_abc") == .web(try #require(URL(string: "https://a.ru/threads/thr_abc"))))
        #expect(try link("/tmp/a%20b.png") == .file(RemoteFile(place: .thread("thr_1"), path: "/tmp/a b.png")))
        #expect(try link("/tmp/a.swift:12") == .file(RemoteFile(place: .thread("thr_1"), path: "/tmp/a.swift")))
        #expect(try link("src/a.swift#L12") == .file(RemoteFile(place: .workspace("env_1"), path: "src/a.swift")))
        #expect(try link("src/a.swift", environment: nil) == nil)
        #expect(try link("mailto:a@b.ru") == .system(try #require(URL(string: "mailto:a@b.ru"))))
    }
}

@MainActor
struct MentionBookTests {
    @Test func loadsOnceNewestFirst() async throws {
        var asked: [String] = []
        let book = MentionBook(source: .init(
            thread: { asked.append($0); return "Тред \($0)" },
            pull: { asked.append($0.name); return PullSummary(title: "PR", state: $0.number == 1 ? .merged : .open) }
        ))
        let merged = PullReference(repo: "a/b", number: 1), open = PullReference(repo: "a/b", number: 2)
        let mentions: [Mention] = [.thread("thr_a", message: nil), .pull(merged, nil), .pull(open, nil), .project("proj_a")]
        func settle(_ count: Int) async throws {
            for _ in 0..<500 where asked.count < count { try await Task.sleep(for: .milliseconds(4)) }
            try await Task.sleep(for: .milliseconds(20))
        }
        book.load(mentions)
        book.load(mentions)
        try await settle(3)
        #expect(asked == ["b #2", "b #1", "thr_a"])
        #expect(book.threads == ["thr_a": "Тред thr_a"])
        #expect(book.pulls[merged]?.state == .merged)
        // Слитый PR уже не изменится, открытый спрашиваем снова.
        book.load(mentions, now: .now + 600)
        try await settle(4)
        #expect(asked.dropFirst(3) == ["b #2"])
    }
}

struct CodeInkTests {
    private func marked(_ code: String, _ language: String) -> [String] {
        CodeInk.marks(in: code, language: language).map { "\($0.kind) \(code[$0.range])" }
    }

    @Test func marksWordsNumbersStringsAndComments() {
        #expect(marked("let a1 = foo.return + 42 // let", "swift") == ["keyword let", "number 42", "comment // let"])
        #expect(marked("x = \"# 5\" # if", "python") == ["string \"# 5\"", "comment # if"])
        #expect(marked("SELECT id FROM t -- 1", "sql") == ["keyword SELECT", "keyword FROM", "comment -- 1"])
    }

    @Test func unknownLanguageStaysPlain() {
        #expect(marked("let a = 1", "").isEmpty)
        #expect(marked("let a = 1", "text").isEmpty)
    }

    @MainActor @Test func inkKeepsEveryCharacter() {
        let code = "for i in 0..<3 { print(\"\(3)\") } // готово\n"
        #expect(String(CodeInk.text(code, language: "swift").characters) == code)
    }
}

@MainActor struct PageLinkTests {
    @Test(arguments: [("https://bb.dev/a", true), ("HTTP://bb.dev", true), ("tel:112", false), ("bb-card://app/card.html", false), ("javascript:alert(1)", false)])
    func agentPageOpensOnlyWebAddresses(address: String, isAllowed: Bool) throws {
        #expect(CardPage.isWeb(try #require(URL(string: address))) == isAllowed)
    }
}

@MainActor struct CardDeskTests {
    @Test func onlyLastTouchedCardsStayAwayFromTheScreen() {
        let desk = CardDesk()
        let pages = (0...CardDesk.touchedLimit).map { index in
            CardPage(key: "\(index)", thread: "t", message: "m", look: .init(isDark: false, scale: 1), service: CardService { throw APIError.signedOut }, desk: desk) {
                .fence(language: "ui", code: "", index: index, status: .closed)
            }
        }
        #expect(!pages.contains(where: \.isTouched))
        for page in pages.dropLast() { desk.touch(page) }
        desk.touch(pages[0])
        desk.touch(pages[CardDesk.touchedLimit])
        #expect(pages.map(\.isTouched) == [true, false, true, true, true], "первой касались снова, поэтому уходит вторая")
    }
}

struct CardHeightTests {
    /// Что показано после каждого сообщения страницы и ждём ли ещё.
    private func shown(_ height: inout CardHeight, _ reports: [CGFloat]) -> [CGFloat?] {
        reports.map { next in
            let waits = height.report(next)
            #expect(waits == (height.shown != next))
            return height.shown
        }
    }

    @Test func loadingPageKeepsItsFormerHeight() {
        var height = CardHeight()
        height.load(expecting: 500)
        #expect(height.shown == nil)
        // Доросла, и дальше меняется сама карточка: её слушаем сразу.
        let steps = shown(&height, [224, 520, 300])
        #expect(steps == [500, 520, 300])
    }

    @Test func shorterCardIsBelievedInTheEnd() {
        var height = CardHeight()
        height.load(expecting: 500)
        let loading = shown(&height, [100, 260])
        #expect(loading == [500, 500])
        height.settle()
        #expect(height.shown == 260)
        let next = shown(&height, [200])
        #expect(next == [200])
    }

    @Test func newCardGrowsAtOnce() {
        var height = CardHeight()
        height.load(expecting: nil)
        let steps = shown(&height, [80, 120])
        #expect(steps == [80, 120])
    }
}

@MainActor struct DiagramTests {
    @Test func readsDrawing() throws {
        let diagram = try #require(Diagram(["svg": "<svg></svg>", "width": 800, "height": 400.5]))
        #expect(diagram.size == CGSize(width: 800, height: 400.5))
        #expect(Diagram(["svg": "<svg></svg>", "width": 0, "height": 10]) == nil)
        #expect(Diagram(["svg": "", "width": 10, "height": 10]) == nil)
        #expect(Diagram(["width": 10, "height": 10]) == nil)
    }

    @Test func pageFollowsTheme() throws {
        let diagram = try #require(Diagram(["svg": "<svg id=\"d\"></svg>", "width": 100, "height": 50]))
        #expect(diagram.page(styles: "", isDark: true).contains("<html class=\"dark\">"))
        #expect(diagram.page(styles: "", isDark: false).contains("<html>"))
        #expect(diagram.page(styles: "a{}", isDark: false).contains("<style>a{}</style>"))
        #expect(diagram.page(styles: "", isDark: false).contains("<svg id=\"d\"></svg>"))
    }

    /// Чем мельче схема на экране, тем сильнее приближает двойное касание.
    @Test func closeUpDependsOnSize() throws {
        let screen = CGSize(width: 400, height: 800)
        let small = try #require(Diagram(["svg": "<svg/>", "width": 200, "height": 200]))
        let large = try #require(Diagram(["svg": "<svg/>", "width": 4000, "height": 1000]))
        #expect(small.closeUp(in: screen) == 2)
        #expect(large.closeUp(in: screen) == 12.5)
    }
}
