import Foundation
import Testing
import LACModels

@Suite("Chat contract models")
struct ChatModelsTests {
    @Test func conversationAndMessageRoundTrip() throws {
        let attachment = MessageAttachment(
            id: fixtureUUID,
            kind: .pdf,
            filename: "notes.pdf",
            mimeType: "application/pdf",
            localAssetID: "asset-notes",
            byteCount: 2_048,
            extractedText: "Extracted notes"
        )
        let conversation = Conversation(
            id: fixtureUUID,
            title: "Family plans",
            isPrivate: false,
            createdByParticipantID: "participant-1",
            createdByName: "David",
            createdByColorIndex: 2,
            defaultModelID: "qwen3",
            createdAt: fixtureDate,
            updatedAt: fixtureDate,
            isDeleted: false,
            hasGeneratedImages: true
        )
        let message = ChatMessage(
            id: fixtureUUID,
            conversationID: conversation.id,
            role: .assistant,
            content: "Here are the plans",
            reasoningContent: "Check the calendar",
            reasoningDurationSeconds: 1.25,
            modelID: "qwen3",
            authorParticipantID: "participant-1",
            authorName: "David",
            status: .sent,
            attachments: [attachment],
            generatedImageAssetID: "image-1",
            revisedImagePrompt: "A calm family calendar",
            createdAt: fixtureDate
        )

        #expect(try roundTrip(conversation) == conversation)
        #expect(try roundTrip(attachment) == attachment)
        #expect(try roundTrip(message) == message)
        #expect(message.conversationID == conversation.id)
        #expect(message.attachments.first?.kind == .pdf)
    }

    @Test func messageDefaultsAndEnumValues() {
        let message = ChatMessage(conversationID: fixtureUUID, role: .user)
        #expect(message.status == .queued)
        #expect(message.attachments.isEmpty)
        #expect(message.content.isEmpty)
        #expect(MessageRole.allCases.count == 3)
        #expect(MessageStatus.allCases.count == 4)
        #expect(AttachmentKind.allCases.count == 4)
        #expect(AttachmentKind.textFile.rawValue == "textFile")
    }

    @Test func failedMessageRetainsFailureMetadata() throws {
        let message = ChatMessage(
            conversationID: fixtureUUID,
            role: .assistant,
            content: "Partial",
            status: .failed,
            failureReason: "cancelled"
        )
        let decoded = try roundTrip(message)
        #expect(decoded.status == .failed)
        #expect(decoded.failureReason == "cancelled")
        #expect(decoded.content == "Partial")
    }
}
