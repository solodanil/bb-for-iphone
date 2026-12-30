import Foundation
import Observation

/// Картинки одной карточки с вопросом: загрузка, повтор и просмотр на весь экран с листанием.
@Observable
final class PictureGallery {
    typealias Picture = PendingInteraction.Picture
    typealias Source = @MainActor (Picture) async throws -> URL

    enum Phase: Hashable { case loading, ready(URL), failed(String) }
    /// Файл пришёл, но это не картинка.
    struct Broken: Error {}

    private(set) var phases: [String: Phase] = [:]
    /// Картинка, которую нажали, пока соседние ещё загружаются.
    private(set) var opening: String?
    /// Что листается в просмотре.
    private(set) var pages: [URL] = []
    /// Открытая страница просмотра.
    var page: URL?

    @ObservationIgnored private var pictures: [Picture] = []
    @ObservationIgnored private let patience: Duration

    /// `patience` — сколько просмотр ждёт соседние картинки, прежде чем открыться без них.
    init(patience: Duration = .seconds(3)) { self.patience = patience }

    /// Незагруженные раньше пробует ещё раз.
    func show(_ pictures: [Picture], from source: @escaping Source) async {
        self.pictures = pictures
        await withTaskGroup(of: Void.self) { group in
            for picture in pictures { group.addTask { await self.load(picture, from: source) } }
        }
    }

    func load(_ picture: Picture, from source: Source) async {
        if case .ready = phases[picture.id] { return }
        phases[picture.id] = .loading
        do {
            phases[picture.id] = .ready(try await source(picture))
        } catch is CancellationError {
            // Карточка ушла с экрана. Вернётся, и загрузка начнётся заново.
        } catch APIError.http(404, _) {
            phases[picture.id] = .failed("Картинки больше нет")
        } catch {
            phases[picture.id] = .failed((error as? APIError)?.message ?? "Картинка не открылась")
        }
    }

    /// Файл есть, но нарисовать его не вышло.
    func fail(_ picture: Picture) { phases[picture.id] = .failed("Картинка не открылась") }

    func open(_ picture: Picture) async {
        guard case .ready(let url) = phases[picture.id], opening == nil else { return }
        opening = picture.id
        defer { opening = nil }
        let limit = ContinuousClock.now + patience
        while pictures.contains(where: { phases[$0.id] == .loading }), ContinuousClock.now < limit { try? await Task.sleep(for: .milliseconds(50)) }
        pages = pictures.compactMap { if case .ready(let url) = phases[$0.id] { url } else { nil } }
        page = url
    }
}
