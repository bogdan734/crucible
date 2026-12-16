import CoreGraphics
import CrucibleAssistant
import CrucibleCore
import CrucibleGeometry
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import CrucibleUI

/// Pictures with a message in the chat: attached from files, sent with it, shown in its row, and kept when the model cannot look at them.
@MainActor @Suite struct ChatAttachmentTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("chat-pictures-\(UUID().uuidString)")

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }

    /// A model that looks at pictures and answers with a word.
    private struct Eyes: LLMProvider {
        let name = "eyes"
        var seesImages: Bool { true }
        func respond(_ conversation: Conversation, tools: [ToolSpec]) -> AsyncThrowingStream<AssistantEvent, any Error> {
            AsyncThrowingStream { continuation in
                continuation.yield(.text("Вижу"))
                continuation.finish()
            }
        }
    }

    private func chat(_ provider: any LLMProvider) -> ChatModel {
        ChatModel(store: ProjectStore(registry: ShapeKinds.registry), runner: nil, library: nil, makeProvider: { _ in provider })
    }

    private func png(_ name: String) throws -> URL {
        let context = try #require(CGContext(
            data: nil, width: 120, height: 80, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 20, y: 20, width: 80, height: 40))
        let url = folder.appendingPathComponent(name)
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    private func pdf(_ name: String, pages: Int) throws -> URL {
        let url = folder.appendingPathComponent(name)
        var box = CGRect(x: 0, y: 0, width: 200, height: 100)
        let context = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
        for _ in 0..<pages {
            context.beginPDFPage(nil)
            context.fill(CGRect(x: 10, y: 10, width: 50, height: 50))
            context.endPDFPage()
        }
        context.closePDF()
        return url
    }

    @Test func aPictureIsAttachedGoesWithTheMessageAndIsShownInItsRow() async throws {
        let chat = chat(Eyes())
        chat.attach([try png("plate.png")])
        #expect(chat.attachments.map(\.name) == ["plate.png"] && chat.error == nil)
        chat.draft = "Построй по чертежу"
        await chat.send()
        #expect(chat.attachments.isEmpty && chat.draft.isEmpty && chat.error == nil)
        guard case .user(_, "Построй по чертежу", let images) = try #require(chat.rows.first) else {
            Issue.record("rows \(chat.rows)")
            return
        }
        #expect(images.count == 1 && images[0].mediaType == "image/png")
    }

    @Test func picturesAloneSendTheRequestToBuildFromTheDrawing() async throws {
        let chat = chat(Eyes())
        chat.attach([try png("plate.png")])
        await chat.send()
        guard case .user(_, let text, let images) = try #require(chat.rows.first) else { return }
        #expect(text == ChatModel.drawingRequest && images.count == 1)
    }

    @Test func nothingIsSentWithNeitherWordsNorPictures() async {
        let chat = chat(Eyes())
        await chat.send()
        #expect(chat.rows.isEmpty && chat.error == nil)
    }

    @Test func eachPageOfAPDFIsAPictureOfItsOwn() throws {
        let chat = chat(Eyes())
        chat.attach([try pdf("sheet.pdf", pages: 2)])
        #expect(chat.attachments.map(\.name) == ["sheet.pdf, стр. 1", "sheet.pdf, стр. 2"])
    }

    @Test func aFileThatCannotBeReadIsToldAboutAndTheOthersStillGo() throws {
        let chat = chat(Eyes())
        let notes = folder.appendingPathComponent("notes.txt")
        try Data("hello".utf8).write(to: notes)
        chat.attach([notes, try png("plate.png")])
        #expect(chat.attachments.map(\.name) == ["plate.png"])
        #expect(chat.error == "notes.txt: это не картинка и не PDF")
    }

    @Test func atMostSixPicturesGoWithOneMessageAndAPictureCanBeTakenOff() throws {
        let chat = chat(Eyes())
        let plate = try png("plate.png")
        chat.attach(Array(repeating: plate, count: 7))
        #expect(chat.attachments.count == 6 && chat.error == "К одному сообщению не больше 6 картинок")
        let first = try #require(chat.attachments.first)
        chat.detach(first.id)
        #expect(chat.attachments.count == 5 && !chat.attachments.contains(first))
    }

    @Test func aModelThatCannotSeeKeepsTheWordsAndThePicturesForAnotherOne() async throws {
        let chat = chat(ScriptedProvider(turns: [[.text("Не увижу")]]))
        chat.attach([try png("plate.png")])
        chat.draft = "Построй по чертежу"
        await chat.send()
        #expect(chat.error == "Модель «scripted» не видит картинки: выберите Claude в меню над чатом" && !chat.busy)
        #expect(chat.draft == "Построй по чертежу" && chat.attachments.count == 1 && chat.rows.isEmpty)
    }

    @Test func thePanelShowsAPictureWaitingToGoAndTheRowOfTheMessageThatCarriedIt() async throws {
        let chat = chat(Eyes())
        func panel() throws -> Int {
            try hostedSnapshot(ChatPanel(model: chat).background(.white), size: CGSize(width: 340, height: 420), name: "chat-attachment").darkPixels
        }
        let empty = try panel()
        chat.attach([try png("plate.png")])
        let waiting = try panel()
        #expect(waiting > empty + 800, "the thumbnail of the picture is drawn: \(empty) -> \(waiting) dark pixels")
        chat.draft = "Построй по чертежу"
        await chat.send()
        let sent = try panel()
        #expect(sent > empty + 800, "the picture stays in the row of its message: \(empty) -> \(sent) dark pixels")
    }
}
