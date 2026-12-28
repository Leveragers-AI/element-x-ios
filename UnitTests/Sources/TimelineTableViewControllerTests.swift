//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import OrderedCollections
import SwiftUI
import Testing

final class TimelineTableViewControllerTests {
    private var window: UIWindow!
    private var controller: TimelineTableViewController!
    private var tableView: UITableView!
    private var items = [RoomTimelineItemProtocol]()
    private let timelineController = TimelineControllerMock(.init(timelineItems: []))
    private let scrollToBottomPublisher = PassthroughSubject<Void, Never>()
    private let start = Date.now
    
    isolated deinit {
        window?.isHidden = true
    }
    
    // MARK: - A reply arrives
    
    @Test("A reply that fits is shown down to its end")
    func shortReply() throws {
        try setupController()
        
        add("reply", lines: 3)
        
        #expect(isAtBottom)
    }
    
    @Test("A reply taller than the screen stops at its start, the question above it, and nothing moves it afterwards")
    func tallReply() async throws {
        try setupController()
        
        add("reply", lines: 100)
        try await waitForScroll()
        
        #expect(!isAtBottom)
        #expect(distanceToTop(of: "question") == 12)
        let distance = distanceToTop(of: "reply")
        
        add("part 2", lines: 100, after: 5)
        #expect(distanceToTop(of: "reply") == distance, "The next part doesn't move the reply.")
        
        add("later", lines: 2, after: 100)
        #expect(distanceToTop(of: "reply") == distance, "Another reply doesn't either.")
        
        controller.barInsets = .init(top: 0, leading: 0, bottom: 200, trailing: 0)
        layout()
        #expect(distanceToTop(of: "reply") == distance, "Nor does a taller composer.")
    }
    
    @Test("A tall question doesn't stay on screen")
    func tallQuestion() async throws {
        try setupController(questionLines: 15)
        
        add("reply", lines: 100)
        try await waitForScroll()
        
        #expect(distanceToTop(of: "reply") == 12)
    }
    
    @Test("The parts of a reply that fits at first are read from the first one")
    func replyInParts() async throws {
        try setupController()
        
        add("part 1", lines: 5)
        #expect(isAtBottom)
        
        add("part 2", lines: 100, after: 5)
        try await waitForScroll()
        
        #expect(distanceToTop(of: "question") == 12)
    }
    
    @Test("A reply that grows too tall is shown from its start")
    func growingReply() async throws {
        try setupController()
        add("reply", lines: 2)
        #expect(isAtBottom)
        
        let viewState = try #require(controller.timelineItemsDictionary[.init("reply")])
        viewState.type = .init(item: makeItem("reply", lines: 100))
        controller.hideTimelineMedia = true // Reloads the rows, they don't resize on their own in a test.
        try await wait { !self.isAtBottom }
        
        #expect(distanceToTop(of: "question") == 12)
    }
    
    // MARK: - The user takes over
    
    @Test("Once the user scrolls, or when they were reading higher up, nothing moves on its own")
    func userScrolls() async throws {
        try setupController()
        add("reply", lines: 100)
        try await waitForScroll()
        
        controller.scrollViewWillBeginDragging(tableView)
        tableView.contentOffset.y -= 150
        controller.scrollViewDidEndDragging(tableView, willDecelerate: false)
        try await waitForScroll()
        let distance = distanceToTop(of: "reply")
        
        add("part 2", lines: 100, after: 5)
        #expect(distanceToTop(of: "reply") == distance)
        try await waitForScroll()
        #expect(distanceToTop(of: "reply") == distance)
    }
    
    @Test("Going to the bottom forgets the reply")
    func scrollToBottom() async throws {
        try setupController()
        add("reply", lines: 100)
        try await waitForScroll()
        #expect(!isAtBottom)
        
        scrollToBottomPublisher.send()
        try await waitForScroll()
        #expect(isAtBottom)
        
        layout()
        #expect(isAtBottom)
    }
    
    @Test("Sending a message goes to the bottom")
    func sendMessage() async throws {
        try setupController()
        add("reply", lines: 100)
        try await waitForScroll()
        #expect(!isAtBottom)
        
        items.append(TextRoomTimelineItem(id: .event(uniqueID: .init("mine"), eventOrTransactionID: .transactionID("mine")),
                                          timestamp: .now, isOutgoing: true, isEditable: true, canBeRepliedTo: true, sender: .test, content: .init(body: "Thanks")))
        update()
        try await waitForScroll()
        
        #expect(isAtBottom)
    }
    
    // MARK: - A room opens
    
    @Test("A room opens at its first unread message when what's unread is taller than the screen, and only what's on screen is marked as read")
    func openUnread() async throws {
        try setupController(unread: [("1", 60), ("2", 60)], readReceipt: .init(eventID: "question", date: start))
        
        #expect(!isAtBottom)
        #expect(distanceToTop(of: "question") == 12)
        try await wait { self.timelineController.sendReadReceiptForCalled }
        #expect(timelineController.sendReadReceiptForReceivedInvocations.map(\.uniqueID.value) == ["1"])
    }
    
    @Test("A room opens at the bottom when everything was read, or when what's unread fits",
          arguments: [("2", 60), ("question", 2)])
    func openAtBottom(readID: String, lines: Int) throws {
        try setupController(unread: [("1", lines), ("2", lines)], readReceipt: .init(eventID: readID, date: start))
        
        #expect(isAtBottom)
    }
    
    @Test("Just after launch, the room opens at the bottom until it's known what was read")
    func openBeforeCatchingUp() async throws {
        let hasCaughtUp = CurrentValueSubject<Bool, Never>(false)
        try setupController(unread: [("1", 60), ("2", 60)], loadedReceipt: .init(eventID: "question", date: .distantPast), hasCaughtUp: hasCaughtUp)
        #expect(isAtBottom)
        
        hasCaughtUp.send(true)
        try await wait { !self.isAtBottom }
        
        #expect(distanceToTop(of: "question") == 12)
    }
    
    // MARK: - The app comes back
    
    @Test("Back in the app, the timeline stops at the first message missed")
    func missedMessages() async throws {
        try setupController(readReceipt: .init(eventID: "question", date: .distantPast), loadedReceipt: .init(eventID: "question", date: .distantPast))
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
        
        add("missed 1", lines: 40, after: 60)
        add("missed 2", lines: 40, after: 1200)
        #expect(isAtBottom)
        
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        try await wait { !self.isAtBottom }
        
        #expect(distanceToTop(of: "question") == 12)
    }
    
    // MARK: - Helpers
    
    private func setupController(questionLines: Int = 2,
                                 unread: [(id: String, lines: Int)] = [],
                                 readReceipt: ReplyStart.ReadReceipt? = .init(eventID: "question", date: .distantPast),
                                 loadedReceipt: ReplyStart.ReadReceipt? = nil,
                                 hasCaughtUp: CurrentValueSubject<Bool, Never> = .init(true)) throws {
        let clientProxy = ClientProxyMock(.init())
        clientProxy.hasCaughtUpPublisher = hasCaughtUp.asCurrentValuePublisher()
        let userSession = UserSessionMock(.init(clientProxy: clientProxy))
        let viewModel = TimelineViewModel(roomProxy: JoinedRoomProxyMock(.init(ownReadReceipt: loadedReceipt)),
                                          readReceipt: hasCaughtUp.value ? readReceipt : nil,
                                          timelineController: timelineController,
                                          userSession: userSession,
                                          mediaPlayerProvider: MediaPlayerProviderMock(),
                                          userIndicatorController: UserIndicatorControllerMock(),
                                          appMediator: AppMediatorMock(.init()),
                                          analyticsService: AnalyticsServiceMock(.init()),
                                          emojiProvider: EmojiProvider(userSettings: .mock()),
                                          linkMetadataProvider: LinkMetadataProvider(userSession: userSession),
                                          timelineControllerFactory: TimelineControllerFactoryMock(.init()))
        controller = TimelineTableViewController(coordinator: .init(viewModelContext: viewModel.context),
                                                 isScrolledToBottom: .constant(true),
                                                 isReadMarkerVisible: .constant(false),
                                                 hasNewMessagesAtBottom: .constant(false),
                                                 floatingDate: .constant(nil),
                                                 scrollToBottomPublisher: scrollToBottomPublisher,
                                                 scrollToFirstItemForDatePublisher: .init(),
                                                 scrollToReadMarkerPublisher: .init())
        tableView = try #require(controller.view.subviews.first as? UITableView)
        
        items = (0..<20).map { makeItem("old \($0)", lines: 7, date: start.addingTimeInterval(-7200)) }
        items.append(makeItem("question", lines: questionLines, date: start.addingTimeInterval(-3600)))
        items += unread.map { makeItem($0.id, lines: $0.lines) }
        controller.isSwitchingTimelines = true // The first items come as a switch.
        update()
        controller.isSwitchingTimelines = false
        
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 700)
        window.rootViewController = controller
        window.isHidden = false
        layout()
    }
    
    private func add(_ id: String, lines: Int, after seconds: TimeInterval = 1) {
        items.append(makeItem(id, lines: lines, date: .now.addingTimeInterval(seconds)))
        update()
    }
    
    private func update() {
        controller.timelineItemsDictionary = .init(uniqueKeysWithValues: items.map { ($0.id.uniqueID, RoomTimelineItemViewState(item: $0, groupStyle: .single)) })
        layout()
    }
    
    private func makeItem(_ id: String, lines: Int, date: Date = .now) -> RoomTimelineItemProtocol {
        TextRoomTimelineItem(id: .event(uniqueID: .init(id), eventOrTransactionID: .eventID(id)),
                             timestamp: date,
                             isOutgoing: false,
                             isEditable: false,
                             canBeRepliedTo: true,
                             sender: .init(id: "@agent:matrix.org"),
                             content: .init(body: Array(repeating: "Line", count: lines).joined(separator: "\n")))
    }
    
    private func layout() {
        for _ in 0..<3 {
            controller.view.setNeedsLayout()
            window?.layoutIfNeeded()
            tableView.layoutIfNeeded()
        }
    }
    
    private var isAtBottom: Bool {
        tableView.contentOffset.y <= -tableView.contentInset.top
    }
    
    /// The space between the top of the visible area and the given message, the table being flipped.
    private func distanceToTop(of id: String) -> CGFloat? {
        guard let row = items.reversed().firstIndex(where: { $0.id.uniqueID.value == id }) else { return nil }
        let index = items.reversed().distance(from: items.reversed().startIndex, to: row)
        let top = tableView.contentOffset.y + tableView.bounds.height - tableView.contentInset.bottom
        return (top - tableView.rectForRow(at: IndexPath(row: index, section: 1)).maxY).rounded()
    }
    
    /// Waits for the scroll to settle, its animation included.
    private func waitForScroll() async throws {
        var offset: CGFloat?
        try await wait(interval: .milliseconds(150)) {
            defer { offset = self.tableView.contentOffset.y }
            return offset == self.tableView.contentOffset.y
        }
        layout()
    }
    
    private func wait(interval: Duration = .milliseconds(20), until condition: @escaping () -> Bool) async throws {
        let ticks = Timer.publish(every: interval / .seconds(1), on: .main, in: .common).autoconnect().map { _ in condition() }
        try await deferFulfillment(ticks, timeout: .seconds(5)) { $0 }.fulfill()
    }
}
