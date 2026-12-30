import Foundation
import Testing
@testable import BBApp

struct ProjectPickerTreeTests {
    private let projects = [Project(id: "p1", name: "Поездка"), Project(id: "p2", name: "Ёлка"), Project(id: "p3", name: "Скрытый"), Project(id: "new", name: "Новый"),
                            Project(id: "proj_personal", name: "Personal", isPersonal: true)]

    private var folders: ProjectFolders {
        ProjectFolders(["layout": ["folders": [["id": "f", "name": "Личное", "color": "green"], ["id": "in", "name": "Дом", "color": "blue"], ["id": "empty", "name": "Пусто"]],
                                   "children": ["root": ["folder:f", "folder:empty", "project:p3"], "folder:f": ["project:p1", "folder:in"], "folder:in": ["project:p2"]],
                                   "hidden": ["project:p3"]],
                        "icons": ["project:p2": "glyph:plane"], "activity": [:]])!
    }

    private var tree: ProjectPickerTree { ProjectPickerTree(projects: projects, folders: folders) }

    @Test func personalComesFirstAndNothingIsLost() {
        #expect(tree.rows(opened: []).map(\.id) == ["project:proj_personal", "folder:f", "project:new", "more"])
        let all = tree.rows(opened: ["folder:f", "folder:in", "more"])
        #expect(all.map(\.id) == ["project:proj_personal", "folder:f", "project:p1", "folder:in", "project:p2", "project:new", "more", "project:p3"])
        #expect(all.map(\.depth) == [0, 0, 1, 1, 2, 0, 0, 1])
        #expect(all.first?.title == "Без проекта" && all[4].art == .glyph("plane", color: "blue"))
        #expect(ProjectPickerTree(projects: projects, folders: nil).rows(opened: []).map(\.project) == ["proj_personal", "p1", "p2", "p3", "new"])
    }

    @Test func searchOpensTheWay() {
        #expect(tree.rows(opened: [], query: "елк").map(\.id) == ["folder:f", "folder:in", "project:p2"])
        #expect(tree.rows(opened: [], query: "личн").map(\.id) == ["folder:f", "project:p1", "folder:in", "project:p2"])
        #expect(tree.rows(opened: [], query: "скр").map(\.id) == ["more", "project:p3"])
        #expect(tree.rows(opened: [], query: "щщ").isEmpty)
        #expect(ProjectPickerTree.best(tree.rows(opened: [], query: "елк"), query: "елк") == "p2")
        #expect(tree.path(to: "p2") == ["folder:in", "folder:f"] && tree.path(to: "p3") == ["more"] && tree.art(of: "p2") == .glyph("plane", color: "blue"))
    }

    @Test func groupsShowEverythingAtOnce() {
        func ids(_ query: String = "") -> [[String]] { tree.groups(query: query).map { [$0.title ?? ""] + $0.rows.compactMap(\.project) } }
        #expect(ids() == [["Личное", "p1", "p2"], ["Без папки", "new"], ["Ещё", "p3"]], "вложенные папки раскрыты, пустых и «Без проекта» нет")
        #expect(ids("елк") == [["Личное", "p2"]] && ids("скр") == [["Ещё", "p3"]] && ids("щщ").isEmpty)
        #expect(tree.groups().first?.rows.last?.art == .glyph("plane", color: "blue"))
        let flat = ProjectPickerTree(projects: projects, folders: nil).groups()
        #expect(flat.count == 1 && flat[0].title == nil && flat[0].rows.map(\.project) == ["p1", "p2", "p3", "new"])
    }

    @Test func recentGoesByLastThread() {
        func thread(_ id: String, _ project: String, _ at: Int) -> ThreadSummary {
            ThreadSummary(["id": .string(id), "title": "т", "projectId": .string(project), "status": "idle", "latestAttentionAt": .int(at)])!
        }
        let threads = [thread("a", "p1", 1_000_000), thread("b", "p2", 3_000_000), thread("c", "p1", 5_000_000), thread("d", "proj_personal", 9_000_000)]
        #expect(tree.recent(threads).map(\.project) == ["p1", "p2"])
    }
}

@MainActor struct ProjectChoiceTests {
    final class Server {
        var answer: ProjectDetection = .project("p1")
        var delay: Duration = .zero
        var asked: [String] = []
        var warmed = 0

        func choice(patience: Duration = .seconds(2)) -> ProjectChoice {
            ProjectChoice(source: .init(warm: { self.warmed += 1 }, detect: { text in
                self.asked.append(text)
                try await Task.sleep(for: self.delay)
                return self.answer
            }), pause: .milliseconds(10), patience: patience)
        }
    }

    private func settle(_ done: () -> Bool) async throws {
        for _ in 0..<400 where !done() { try await Task.sleep(for: .milliseconds(5)) }
        #expect(done())
    }

    @Test func checksOnlyNoticeableChanges() {
        #expect(!ProjectChoice.isWorthChecking(nil, "коротко"))
        #expect(ProjectChoice.isWorthChecking(nil, "билеты в Грузию"))
        #expect(!ProjectChoice.isWorthChecking("билеты в Грузию", "билеты в Грузию!"))
        #expect(ProjectChoice.isWorthChecking("билеты в Грузию", "билеты в Грузию и отель на три ночи"))
    }

    @Test func picksByTextAndGoesBack() async throws {
        let server = Server(), choice = server.choice()
        choice.textChanged("билеты в Грузию")
        try await settle { choice.selected == "p1" }
        #expect(choice.previous == ProjectChoice.personal)
        choice.undo()
        #expect(choice.selected == ProjectChoice.personal && choice.previous == nil)
        // После возврата проект больше не меняется сам, даже при отправке.
        #expect(await choice.settled(for: "билеты в Грузию и отель на три ночи") == ProjectChoice.personal)
        #expect(server.asked.count == 1)
    }

    @Test func secondTapDropsTheProject() async throws {
        let server = Server(), choice = server.choice()
        choice.textChanged("билеты в Грузию")
        try await settle { choice.selected == "p1" }
        #expect(server.warmed == 1 && server.asked.count == 1)
        choice.drop()
        #expect(choice.selected == ProjectChoice.personal)
        // От проекта отказались: он больше не подбирается сам, даже при отправке.
        choice.textChanged("билеты в Грузию и отель на три ночи")
        #expect(await choice.settled(for: "билеты в Грузию и отель на три ночи") == ProjectChoice.personal)
        #expect(server.asked.count == 1)
        choice.sent()
        #expect(await choice.settled(for: "билеты в Грузию") == "p1")
    }

    @Test func dropWithoutTextLetsTheTextChoose() async throws {
        let server = Server(), choice = server.choice()
        choice.pick("p2")
        choice.textChanged("билеты в Грузию")
        try await Task.sleep(for: .milliseconds(60))
        #expect(choice.selected == "p2" && server.asked.isEmpty, "выбранное тапом текст не меняет")
        choice.textChanged("")
        choice.drop()
        #expect(choice.selected == ProjectChoice.personal)
        choice.textChanged("билеты в Грузию")
        try await settle { choice.selected == "p1" }
        // Отказ касается только написанного: новый текст снова подбирает проект.
        choice.drop()
        choice.textChanged("")
        choice.textChanged("билеты в Грузию")
        try await settle { choice.selected == "p1" }
    }

    @Test func noneMeansWithoutProjectAndUnclearKeeps() async throws {
        let server = Server(), choice = server.choice()
        #expect(await choice.settled(for: "билеты в Грузию") == "p1")
        choice.sent()
        server.answer = .unclear
        #expect(await choice.settled(for: "поправь ту самую кнопку") == "p1")
        choice.sent()
        server.answer = .none
        #expect(await choice.settled(for: "какая завтра погода") == ProjectChoice.personal)
    }

    @Test func handPickWinsOverLateAnswer() async throws {
        let server = Server(), choice = server.choice()
        server.delay = .milliseconds(80)
        choice.textChanged("билеты в Грузию")
        try await settle { choice.isAsking }
        choice.pick("p2")
        try await Task.sleep(for: .milliseconds(150))
        #expect(choice.selected == "p2" && !choice.isAsking)
    }

    @Test func sendingDoesNotWaitForever() async throws {
        let server = Server(), choice = server.choice(patience: .milliseconds(60))
        server.delay = .milliseconds(200)
        #expect(await choice.settled(for: "билеты в Грузию") == ProjectChoice.personal)
        try await Task.sleep(for: .milliseconds(250))
        #expect(choice.selected == ProjectChoice.personal)
    }

    @Test func sendingAsksAboutTheWholeText() async throws {
        let server = Server(), choice = server.choice()
        server.delay = .milliseconds(60)
        choice.textChanged("билеты в Грузию")
        try await settle { choice.isAsking }
        server.answer = .project("p2")
        let whole = "билеты в Грузию не нужны, поправь лучше кнопку на сайте"
        #expect(await choice.settled(for: whole) == "p2")
        #expect(server.asked == ["билеты в Грузию", whole])
    }

    @Test func clearedTextForgetsTheAnswer() async throws {
        let server = Server(), choice = server.choice()
        server.delay = .milliseconds(60)
        choice.textChanged("билеты в Грузию")
        try await settle { choice.isAsking }
        choice.textChanged("")
        try await Task.sleep(for: .milliseconds(120))
        #expect(choice.selected == ProjectChoice.personal)
    }
}
