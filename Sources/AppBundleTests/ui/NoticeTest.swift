@testable import AppBundle
import Common
import SwiftUI
import Testing

struct NoticeQueueTest {
    private let one = Notice(content: .workspace(name: "1", apps: []))
    private let two = Notice(content: .workspace(name: "2", apps: []))

    private func message(_ title: String) -> Notice {
        Notice(content: .message(title: title, detail: nil, app: nil, workspace: nil))
    }

    @Test func switchingFastOnlyShowsTheLastWorkspace() {
        var queue = NoticeQueue()
        assertEquals(queue.show(one), true)
        assertEquals(queue.show(two), true)
        assertEquals(queue.current, two)
        queue.advance()
        assertEquals(queue.current, nil)
    }

    @Test func switchingWorkspacesNeverHidesAMessage() {
        var queue = NoticeQueue()
        assertEquals(queue.show(one), true)
        assertEquals(queue.show(message("a")), true)
        assertEquals(queue.show(two), false)
        assertEquals(queue.current, message("a"))
        queue.advance()
        assertEquals(queue.current, nil)
    }

    @Test func messagesAreReadOneAfterAnother() {
        var queue = NoticeQueue()
        assertEquals(queue.show(message("a")), true)
        for title in ["a", "b", "b", "c"] { assertEquals(queue.show(message(title)), false) }
        assertEquals(queue.pending, [message("b"), message("c")])
        queue.advance()
        assertEquals(queue.current, message("b"))
    }

    @Test func manyMessagesKeepTheNewestOnes() {
        var queue = NoticeQueue()
        for title in ["a", "b", "c", "d", "e"] { _ = queue.show(message(title)) }
        assertEquals(queue.pending, [message("c"), message("d"), message("e")])
    }

    @Test func workspaceNoticesAreShorterThanMessages() {
        var queue = NoticeQueue()
        _ = queue.show(one)
        let workspaceSeconds = queue.visibleSeconds
        _ = queue.show(message("a"))
        #expect(workspaceSeconds < 1 && queue.visibleSeconds > 2)
    }

    @MainActor
    @Test func workspaceNoticeOption() {
        assertEquals(parseConfig("").config.showWorkspaceNotice, true)
        assertEquals(parseConfig("show-workspace-notice = false").config.showWorkspaceNotice, false)
    }

    @MainActor
    @Test func everyNoticePositionCanBeConfigured() {
        assertEquals(parseConfig("").config.noticePosition, .topCenter)
        for position in NoticePosition.allCases {
            let parsed = parseConfig("notice-position = '\(position.rawValue)'")
            assertEquals(parsed.errors.count, 0)
            assertEquals(parsed.config.noticePosition, position)
        }
        let wrong = parseConfig("notice-position = 'top'")
        assertEquals(wrong.errors.count, 1)
        assertEquals(wrong.config.noticePosition, .topCenter)
    }

    /// AppKit coordinates: y grows upwards
    @Test func noticesGoToCentersAndCorners() {
        let area = CGRect(x: 100, y: 50, width: 1000, height: 800)
        func origin(_ position: NoticePosition) -> CGPoint {
            position.frame(CGSize(width: 200, height: 100), in: area, margin: 10).origin
        }
        assertEquals(origin(.topLeft), CGPoint(x: 110, y: 740))
        assertEquals(origin(.topCenter), CGPoint(x: 500, y: 740))
        assertEquals(origin(.topRight), CGPoint(x: 890, y: 740))
        assertEquals(origin(.centerLeft), CGPoint(x: 110, y: 400))
        assertEquals(origin(.center), CGPoint(x: 500, y: 400))
        assertEquals(origin(.centerRight), CGPoint(x: 890, y: 400))
        assertEquals(origin(.bottomLeft), CGPoint(x: 110, y: 60))
        assertEquals(origin(.bottomCenter), CGPoint(x: 500, y: 60))
        assertEquals(origin(.bottomRight), CGPoint(x: 890, y: 60))
    }

    /// A hosting view as the content view resizes the window by itself, which crashed the app
    @MainActor
    @Test func theNoticeViewCantResizeItsPanel() throws {
        let content = try #require(NoticePanel.shared.contentView)
        #expect(!(content is NSHostingView<NoticeView>))
        #expect(content.subviews.first is NSHostingView<NoticeView>)
        assertEquals(content.frame.size, CGSize(width: 640, height: 120))
    }
}
