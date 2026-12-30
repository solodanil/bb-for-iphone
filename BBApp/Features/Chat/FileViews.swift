import QuickLook
import SwiftUI

/// Плитка вложения из макета: фото 84×84, файл 196×84.
struct FileTile: View {
    let name: String
    let size: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Icon("glyph-file").foregroundStyle(BBColor.text)
            Text(name).font(.bb(.subheadline, .medium)).foregroundStyle(BBColor.text).lineLimit(1).truncationMode(.middle).padding(.top, 2)
            if let size { Text(Self.size(size)).font(.bb(.footnote)).foregroundStyle(BBColor.secondary).padding(.top, 1) }
        }
        .padding(.horizontal, 12)
        .frame(width: 196, alignment: .leading)
        .frame(minHeight: 84)
        .background(BBColor.bubble, in: .rect(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    static func size(_ bytes: Int) -> String {
        switch bytes {
        case ..<1024: "\(bytes) Б"
        case ..<(1024 * 1024): "\(bytes / 1024) КБ"
        default: (Double(bytes) / 1_048_576).formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "ru_RU"))) + " МБ"
        }
    }
}

/// Вложение, которое ещё лежит на телефоне.
struct LocalAttachmentTile: View {
    /// Пусто, пока файл готовится: виден только `pending`.
    let attachment: Attachment?
    var pending: PendingFile?
    @State private var image: UIImage?

    private var preview: UIImage? { pending?.preview }

    var body: some View {
        if attachment?.isImage ?? pending?.isImage ?? true {
            BBColor.bubble
                .overlay { if let image = image ?? preview { Image(uiImage: image).resizable().scaledToFill() } }
                .frame(width: 84, height: 84)
                .clipShape(.rect(cornerRadius: 16, style: .continuous))
                // Миниатюра с телефона остаётся, пока из файла не прочитана своя.
                .onAppear { image = image ?? preview }
                .task(id: attachment?.id) {
                    guard let attachment, let ready = await RemoteFiles.thumbnail(attachment.file, maxSide: 300) else { return }
                    image = UIImage(cgImage: ready)
                }
                .accessibilityLabel("Фото")
        } else {
            FileTile(name: attachment?.name ?? pending?.name ?? "", size: attachment?.size)
        }
    }
}

/// Фото и файлы под сообщением человека.
struct MessageFiles: View {
    let files: [RemoteFile]

    var body: some View {
        // Плитки прижаты вправо, а лишние уходят за левый край и листаются.
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(files) { file in
                    RemoteFileView(file: file) { image in
                        if file.isImage {
                            BBColor.bubble
                                .overlay { if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() } }
                                .frame(width: 84, height: 84)
                                .clipShape(.rect(cornerRadius: 16, style: .continuous))
                        } else {
                            FileTile(name: file.name, size: file.size)
                        }
                    }
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .defaultScrollAnchor(.trailing)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

/// Картинка в ответе агента, во всю ширину ленты.
struct AnswerImage: View {
    let file: RemoteFile

    var body: some View {
        RemoteFileView(file: file, maxSide: 1200) { image in
            Group {
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFit().frame(maxHeight: 460)
                } else {
                    BBColor.block.frame(height: 200)
                }
            }
            .clipShape(.rect(cornerRadius: 16, style: .continuous))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .growsAboveScreen()
    }
}

/// Качает файл, показывает миниатюру и по касанию открывает системный просмотр.
private struct RemoteFileView<Content: View>: View {
    @Environment(AppModel.self) private var model
    let file: RemoteFile
    var maxSide = 300
    @ViewBuilder let content: (CGImage?) -> Content

    @State private var image: CGImage?
    @State private var problem: String?
    @State private var isOpening = false
    @State private var preview: URL?

    var body: some View {
        Button(action: open) {
            content(image)
                .overlay {
                    if isOpening {
                        WorkingMark()
                    } else if let problem {
                        Text(problem).font(.bb(.footnote)).foregroundStyle(BBColor.secondary).multilineTextAlignment(.center).padding(6)
                    }
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .quickLookPreview($preview)
        .task(id: file) { if file.isImage || maxSide > 300 { await load() } }
        .accessibilityLabel(file.name)
        .accessibilityHint("Открыть")
    }

    private func load() async {
        guard image == nil else { return }
        do {
            let url = try await model.localCopy(of: file)
            image = await RemoteFiles.thumbnail(url, maxSide: maxSide)
            problem = image == nil ? "Не картинка" : nil
            // Сайт мог ответить страницей вместо картинки: в следующий раз спросим снова. Открытый в просмотре файл не трогаем.
            if image == nil, preview == nil, case .web = file.place { RemoteFiles.forget(file) }
        } catch is CancellationError {
        } catch {
            problem = (error as? APIError)?.message ?? "Не открылось"
        }
    }

    private func open() {
        guard !isOpening else { return }
        isOpening = true
        problem = nil
        Task {
            do { preview = try await model.localCopy(of: file) } catch { problem = (error as? APIError)?.message ?? "Не открылось" }
            isOpening = false
            await load()
        }
    }
}
