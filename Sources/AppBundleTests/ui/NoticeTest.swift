@testable import AppBundle
import Common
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
}
