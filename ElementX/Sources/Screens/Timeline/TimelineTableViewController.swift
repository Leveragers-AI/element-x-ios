//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Algorithms
import Combine
import Compound
import MatrixRustSDK
import OrderedCollections
import SwiftUI

/// A table view cell that displays a timeline item in a room. The cell is intended
/// to be configured to display a SwiftUI view and not use any UIKit.
class TimelineItemCell: UITableViewCell {
    static let reuseIdentifier = "TimelineItemCell"
    
    var item: RoomTimelineItemViewState?
    
    override func prepareForReuse() {
        item = nil
    }
}

/// A table view cell that displays member typing notifications. The cell is intended
/// to be configured to display a SwiftUI view and not use any UIKit.
class TimelineTypingIndicatorCell: UITableViewCell {
    static let reuseIdentifier = "TimelineTypingIndicatorCell"
}

/// Leveragers: a table view that tells when its rows moved, and when an assistive technology scrolls it.
private class TimelineUITableView: UITableView {
    var didLayoutRows: (() -> Void)?
    var willScrollWithAccessibility: (() -> Void)?
    
    override func layoutSubviews() {
        super.layoutSubviews()
        didLayoutRows?()
    }
    
    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        willScrollWithAccessibility?()
        return super.accessibilityScroll(direction)
    }
}

class TypingMembersObservableObject: ObservableObject {
    @Published var members: [String] = []
    /// Leveragers: the message just above.
    @Published var lastMessage: LastMessage?
    
    init(members: [String]) {
        self.members = members
    }
}

/// A table view controller that displays the timeline of a room.
///
/// This class subclasses `UIViewController` as `UITableViewController` adds some
/// extra keyboard handling magic that wasn't playing well with SwiftUI (as of iOS 16.1).
/// Also this TableViewController uses a **flipped tableview**
class TimelineTableViewController: UIViewController {
    private let coordinator: TimelineViewRepresentable.Coordinator
    private let tableView = TimelineUITableView(frame: .zero, style: .plain)
    
    var timelineItemsDictionary = OrderedDictionary<TimelineItemIdentifier.UniqueID, RoomTimelineItemViewState>() {
        didSet {
            guard canApplySnapshot else {
                hasPendingItems = true
                return
            }
            
            applySnapshot()
            
            sendLastVisibleItemReadReceipt()
        }
    }
    
    /// Whether or not it is safe to update the data source with the latest items.
    private var canApplySnapshot: Bool {
        if isLive {
            // Backward pagination jumps if items are inserted whilst actively dragging.
            !isDraggingScrollView
        } else {
            // Forward pagination breaks inertial scrolling when fixing the offset.
            !scrollViewIsScrolling
        }
    }
    
    /// Leveragers: while something covers the conversation, the user is away from it as when they leave the app.
    var isCovered = false {
        didSet { updatePresence() }
    }
    
    private var hasLeftApp = false {
        didSet { updatePresence() }
    }
    
    /// There are pending items in `timelineItemsDictionary` that haven't been applied to the data source.
    private var hasPendingItems = false
    
    /// The scroll view is scrolling either directly with a drag or indirectly with inertia.
    private var scrollViewIsScrolling = false {
        didSet {
            if !scrollViewIsScrolling, hasPendingItems, !isLive {
                hasPendingItems = false
                applySnapshot()
            }
        }
    }
    
    /// The scroll view is being dragged by the user (doesn't include scrolling with inertia)
    private var isDraggingScrollView = false {
        didSet {
            if !isDraggingScrollView, hasPendingItems, isLive {
                hasPendingItems = false
                applySnapshot()
            }
        }
    }
    
    /// Whether or not the current timeline is live or built around an event ID.
    var isLive = true {
        didSet {
            // Update isScrolledToBottom when switching back to a live timeline.
            if isLive {
                scrollViewDidScroll(tableView)
            }
        }
    }
    
    /// The state of pagination (in both directions) of the current timeline.
    var paginationState: TimelinePaginationState = .initial {
        didSet {
            // Paginate again if the threshold hasn't been satisfied.
            paginatePublisher.send(())
        }
    }
    
    /// Whether the table view is about to load items from a new timeline or not.
    var isSwitchingTimelines = false
    
    /// The focussed event if navigating to an event permalink within the room.
    var focussedEvent: TimelineState.FocussedEvent? {
        didSet {
            guard let focussedEvent, focussedEvent.appearance != .hasAppeared else { return }
            scrollToItem(eventID: focussedEvent.eventID, animated: focussedEvent.appearance == .animated)
        }
    }
    
    var hideTimelineMedia = false {
        didSet {
            guard let snapshot = dataSource?.snapshot() else { return }
            dataSource?.applySnapshotUsingReloadData(snapshot)
        }
    }
    
    /// Used to hold an observable object that the typing indicator can use
    let typingMembers = TypingMembersObservableObject(members: [])
    
    /// Updates the typing members but also updates table view items
    func setTypingMembers(_ members: [String]) {
        DispatchQueue.main.async {
            // Avoid `Publishing changes from within view update` warnings
            self.typingMembers.members = members
        }
    }
    
    /// Leveragers: updates the message above the typing members.
    func setLastMessage(_ lastMessage: LastMessage?) {
        DispatchQueue.main.async {
            self.typingMembers.lastMessage = lastMessage
        }
    }
    
    @Binding private var isScrolledToBottom: Bool
    @Binding private var isReadMarkerVisible: Bool
    @Binding private var hasNewMessagesAtBottom: Bool
    @Binding private var floatingDate: Date?
    
    /// The unique ID of the read marker (NEW banner) currently in the timeline, if any.
    /// Updated by `TimelineViewRepresentable.updateUIViewController` whenever it changes.
    var readMarkerUniqueID: TimelineItemIdentifier.UniqueID?
    
    /// A work item used to auto-hide the floating date badge after scrolling stops.
    private var floatingDateHideWorkItem: DispatchWorkItem?
    
    private var timelineItemsIDs: [TimelineItemIdentifier.UniqueID] {
        timelineItemsDictionary.keys.elements.reversed()
    }
    
    /// The table's diffable data source.
    private var dataSource: UITableViewDiffableDataSource<TimelineSection, TimelineItemIdentifier.UniqueID>?
    /// The IDs of the pagination indicators, which aren't part of the timeline's content.
    private static let paginationIndicatorIDs: Set<TimelineItemIdentifier.UniqueID> = [PaginationIndicatorRoomTimelineItem(position: .start).id.uniqueID,
                                                                                       PaginationIndicatorRoomTimelineItem(position: .end).id.uniqueID]
    private var cancellables = Set<AnyCancellable>()
    
    /// A publisher used to throttle back pagination requests.
    ///
    /// Our view actions get wrapped in a `Task` so it is possible that a second call in
    /// quick succession can execute before ``paginationState`` acknowledges that
    /// pagination is in progress.
    private let paginatePublisher = PassthroughSubject<Void, Never>()
    
    /// A value to determine the scroll velocity threshold to detect a change in direction of the scroll view
    private let scrollVelocityThreshold: CGFloat = 50.0
    /// A publisher used to throttle scroll direction changes
    private let scrollDirectionPublisher = PassthroughSubject<ScrollDirection, Never>()
    /// Whether or not the view has been shown on screen yet.
    private var hasAppearedOnce = false
    
    /// Leveragers: how a reply taller than the screen is read from its start.
    private var replyReading = ReplyReading()
    
    init(coordinator: TimelineViewRepresentable.Coordinator,
         isScrolledToBottom: Binding<Bool>,
         isReadMarkerVisible: Binding<Bool>,
         hasNewMessagesAtBottom: Binding<Bool>,
         floatingDate: Binding<Date?>,
         scrollToBottomPublisher: PassthroughSubject<Void, Never>,
         scrollToFirstItemForDatePublisher: PassthroughSubject<Void, Never>,
         scrollToReadMarkerPublisher: PassthroughSubject<TimelineItemIdentifier.UniqueID, Never>) {
        self.coordinator = coordinator
        _isScrolledToBottom = isScrolledToBottom
        _isReadMarkerVisible = isReadMarkerVisible
        _hasNewMessagesAtBottom = hasNewMessagesAtBottom
        _floatingDate = floatingDate
        
        super.init(nibName: nil, bundle: nil)
        
        tableView.register(TimelineItemCell.self, forCellReuseIdentifier: TimelineItemCell.reuseIdentifier)
        tableView.register(TimelineTypingIndicatorCell.self, forCellReuseIdentifier: TimelineTypingIndicatorCell.reuseIdentifier)
        tableView.separatorStyle = .none
        tableView.allowsSelection = false
        tableView.keyboardDismissMode = .onDrag
        // Leveragers: a tap on the conversation also closes the keyboard, like in other messaging apps.
        let keyboardDismissTap = UITapGestureRecognizer(target: self, action: #selector(dismissKeyboard))
        keyboardDismissTap.cancelsTouchesInView = false
        keyboardDismissTap.delegate = self
        tableView.addGestureRecognizer(keyboardDismissTap)
        tableView.backgroundColor = .compound.bgCanvasDefault
        
        // The tableview is flipped to display the newest items at the bottom.
        tableView.transform = CGAffineTransform(scaleX: 1, y: -1)
        // Leveragers: the insets under the bars are set by `barInsets`, flipped like the table.
        tableView.contentInsetAdjustmentBehavior = .never
        view.clipsToBounds = false
        if #available(iOS 26, *) {
            // The system edge effects don't follow the flip, `TimelineView` draws its own.
            tableView.topEdgeEffect.isHidden = true
            tableView.bottomEdgeEffect.isHidden = true
        }
        view.addSubview(tableView)
        
        // Prevents XCUITest from invoking the diffable dataSource's cellProvider
        // for each possible cell, causing layout issues
        tableView.accessibilityElementsHidden = ProcessInfo.shouldDisableTimelineAccessibility
        
        tableView.didLayoutRows = { [weak self] in self?.updateReplyPosition() }
        tableView.willScrollWithAccessibility = { [weak self] in self?.forgetReply() }
        
        scrollToBottomPublisher
            .sink { [weak self] _ in
                self?.forgetReply()
                self?.scrollToNewestItem(animated: true)
            }
            .store(in: &cancellables)
        
        scrollToFirstItemForDatePublisher
            .sink { [weak self] _ in
                self?.scrollToFirstItemForCurrentDate()
            }
            .store(in: &cancellables)
        
        scrollToReadMarkerPublisher
            .sink { [weak self] uniqueID in
                self?.scrollToItem(uniqueID: uniqueID, animated: true)
            }
            .store(in: &cancellables)
        
        paginatePublisher
            .collect(.byTime(DispatchQueue.main, 0.1))
            .sink { [weak self] _ in
                self?.paginateIfNeeded()
            }
            .store(in: &cancellables)
        
        scrollDirectionPublisher
            .throttle(for: 0.5, scheduler: DispatchQueue.main, latest: true)
            .removeDuplicates()
            .sink { direction in
                coordinator.send(viewAction: .hasScrolled(direction: direction))
            }
            .store(in: &cancellables)
        
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.hasLeftApp = false }
            .store(in: &cancellables)
        
        NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)
            .sink { [weak self] _ in self?.hasLeftApp = true }
            .store(in: &cancellables)
        
        configureDataSource()
    }
    
    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not available.")
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        
        sendLastVisibleItemReadReceipt()
        
        guard !hasAppearedOnce else { return }
        tableView.contentOffset.y = newestContentOffset - 1
        hasAppearedOnce = true
        tableView.setNeedsLayout()
        paginatePublisher.send()
    }
    
    /// Leveragers: the heights of the navigation bar (top) and of the composer (bottom) the timeline scrolls under.
    var barInsets = EdgeInsets() {
        didSet {
            guard barInsets != oldValue else { return }
            let wasShowingNewest = tableView.contentOffset.y <= newestContentOffset
            // The table is flipped: its top inset sits under the composer, its bottom inset under the navigation bar.
            // Rounded as the table rounds its offset to pixels, and wouldn't be seen as showing the newest item otherwise.
            let insets = UIEdgeInsets(top: barInsets.bottom.rounded(.up), left: 0, bottom: barInsets.top, right: 0)
            tableView.contentInset = insets
            tableView.verticalScrollIndicatorInsets = insets
            layoutTableView()
            if wasShowingNewest {
                tableView.contentOffset.y = newestContentOffset - 1
            }
        }
    }
    
    /// The content offset showing the newest item just above the composer.
    private var newestContentOffset: CGFloat {
        -tableView.contentInset.top
    }
    
    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        
        layoutTableView()
    }
    
    /// Leveragers: the view controller stays within the safe area, so the cells never inherit the bars' safe area
    /// (they would pad themselves with it). Only the table reaches out under the bars, by `barInsets`.
    private func layoutTableView() {
        let frame = CGRect(x: 0,
                           y: -barInsets.top,
                           width: view.frame.width,
                           height: view.frame.height + barInsets.top + barInsets.bottom)
        guard tableView.frame != frame else { return }
        tableView.frame = frame
    }
    
    /// Configures a diffable data source for the timeline's table view.
    private func configureDataSource() {
        dataSource = .init(tableView: tableView) { [weak self] tableView, indexPath, id in
            switch id {
            case TimelineItemIdentifier.UniqueID(TimelineTypingIndicatorCell.reuseIdentifier):
                let cell = tableView.dequeueReusableCell(withIdentifier: TimelineTypingIndicatorCell.reuseIdentifier, for: indexPath)
                guard let self else {
                    return cell
                }
                
                cell.contentConfiguration = UIHostingConfiguration {
                    TypingIndicatorView(typingMembers: self.typingMembers, cellMargin: tableView.layoutMargins.left) // Leveragers: the margin.
                        .environment(\.timelineContext, self.coordinator.context)
                }
                .margins(.vertical, 0)
                .minSize(height: 0)
                .background(Color.clear)
                
                // Flipping the cell can create some issues with cell resizing, so flip the content View
                cell.contentView.transform = CGAffineTransform(scaleX: 1, y: -1)
                cell.accessibilityElements = [cell.contentView] // Ensure VoiceOver reads the content view only
                
                return cell
            default:
                let cell = tableView.dequeueReusableCell(withIdentifier: TimelineItemCell.reuseIdentifier, for: indexPath)
                guard let self, let cell = cell as? TimelineItemCell else { return cell }
                
                let viewState = timelineItemsDictionary[id]
                cell.item = viewState
                guard let viewState else {
                    return cell
                }
                
                cell.contentConfiguration = contentConfiguration(for: viewState)
                
                // Flipping the cell can create some issues with cell resizing, so flip the content View
                cell.contentView.transform = CGAffineTransform(scaleX: 1, y: -1)
                return cell
            }
        }
        
        // We only animate when there's a new last message, so its safe
        // to animate from the bottom (which is the top as we're flipped).
        dataSource?.defaultRowAnimation = (UIAccessibility.isReduceMotionEnabled ? .none : .top)
        tableView.delegate = self
        
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(accessibilityReduceMotionDidChange),
                                               name: UIAccessibility.reduceMotionStatusDidChangeNotification,
                                               object: nil)
    }
    
    private func contentConfiguration(for viewState: RoomTimelineItemViewState) -> UIContentConfiguration {
        UIHostingConfiguration { [coordinator, hideTimelineMedia] in
            RoomTimelineItemView(viewState: viewState)
                .id(viewState.id)
                .frame(maxWidth: .infinity, alignment: .leading)
                .environmentObject(coordinator.context) // Attempted fix at a crash in TimelineItemContextMenu
                .environment(\.timelineContext, coordinator.context)
                .environment(\.shouldAutomaticallyLoadImages, !hideTimelineMedia)
        }
        .margins(.all, 0) // Margins are handled in the stylers
        .minSize(height: 1)
        .background(Color.clear)
    }
    
    @objc private func accessibilityReduceMotionDidChange() {
        dataSource?.defaultRowAnimation = (UIAccessibility.isReduceMotionEnabled ? .none : .top)
    }
    
    /// Updates the table view with the latest items from the ``timelineItems`` array. After
    /// updating the data, the table will be scrolled to the bottom if it was visible otherwise
    /// the scroll position will be updated to maintain the position of the last visible item.
    private func applySnapshot() {
        guard let dataSource else { return }
        
        var snapshot = NSDiffableDataSourceSnapshot<TimelineSection, TimelineItemIdentifier.UniqueID>()
        
        // We don't want to display the typing notification in this timeline
        if coordinator.context.viewState.timelineKind != .pinned {
            snapshot.appendSections([.typingIndicator])
            snapshot.appendItems([TimelineItemIdentifier.UniqueID(TimelineTypingIndicatorCell.reuseIdentifier)])
        }
        snapshot.appendSections([.main])
        snapshot.appendItems(timelineItemsIDs)
        
        let currentSnapshot = dataSource.snapshot()
        
        // We only animate when new items come at the end of a live timeline, ignoring transitions through empty.
        // A timeline that only shows its pagination indicators is still empty, its first items aren't new messages.
        let snapshotMainItemIDs = snapshot.mainItemIdentifiers.trimming { Self.paginationIndicatorIDs.contains($0) }
        let currentMainItemIDs = currentSnapshot.mainItemIdentifiers.trimming { Self.paginationIndicatorIDs.contains($0) }
        let newestItemIDChanged = !snapshotMainItemIDs.isEmpty && !currentMainItemIDs.isEmpty && snapshotMainItemIDs.first != currentMainItemIDs.first
        // Leveragers: the decision is made before the reply is inserted, never by going down then back up.
        let replyUpdate = updateReplyStart()
        let animated = isLive && !isSwitchingTimelines && newestItemIDChanged && replyUpdate.canAnimateInsertion
        
        let layout: Layout? = if !isLive, newestItemIDChanged {
            snapshotLayout()
        } else {
            nil
        }
        
        replyReading.isUpdatingRows = true
        dataSource.apply(snapshot, animatingDifferences: animated)
        replyReading.isUpdatingRows = false
        
        if let focussedEvent, focussedEvent.appearance != .hasAppeared {
            scrollToItem(eventID: focussedEvent.eventID, animated: focussedEvent.appearance == .animated)
        } else if let layout {
            restoreLayout(layout)
        } else if isSwitchingTimelines {
            scrollToNewestItem(animated: false)
        } else {
            finishReplyUpdate(replyUpdate)
        }
        
        if isSwitchingTimelines {
            coordinator.send(viewAction: .hasSwitchedTimeline)
        }
        
        // Re-evaluate after the snapshot has been applied so the new layout is reflected.
        DispatchQueue.main.async { [weak self] in
            self?.updateReadMarkerVisibility()
            
            // Make sure we paginate with the final timeline geometry
            self?.paginatePublisher.send(())
        }
    }
    
    /// Scrolls to the newest item in the timeline.
    private func scrollToNewestItem(animated: Bool) {
        guard !timelineItemsIDs.isEmpty else {
            return
        }
        replyReading.isReturningToNewest = animated && tableView.contentOffset.y > newestContentOffset
        tableView.scrollToRow(at: IndexPath(item: 0, section: 0), at: .top, animated: animated)
        scrollDirectionPublisher.send(.bottom)
    }
    
    /// Scrolls to the oldest item in the timeline.
    private func scrollToOldestItem(animated: Bool) {
        // The data source can lag behind timelineItemsIDs, so scroll against the table's actual
        // contents to avoid targeting a section or row that doesn't exist yet.
        guard tableView.numberOfSections > 1,
              tableView.numberOfRows(inSection: 1) > 0 else {
            return
        }
        forgetReply()
        tableView.scrollToRow(at: IndexPath(item: tableView.numberOfRows(inSection: 1) - 1, section: 1), at: .bottom, animated: animated)
        scrollDirectionPublisher.send(.top)
    }
    
    /// Scrolls to the item with the corresponding unique ID. Used to jump to virtual items like
    /// the read marker that have no event ID. Positions the item near the middle of the viewport
    /// so the user can see what's above and below the marker.
    private func scrollToItem(uniqueID: TimelineItemIdentifier.UniqueID, animated: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let indexPath = dataSource?.indexPath(for: uniqueID) else { return }
            forgetReply()
            tableView.scrollToRow(at: indexPath, at: .middle, animated: animated)
        }
    }
    
    /// Scrolls to the item with the corresponding event ID if loaded in the timeline.
    private func scrollToItem(eventID: String, animated: Bool) {
        DispatchQueue.main.async { [weak self] in // Fixes #2805
            guard let self else { return }
            if let kvPair = timelineItemsDictionary.first(where: { $0.value.identifier.eventID == eventID }),
               let indexPath = dataSource?.indexPath(for: kvPair.key) {
                forgetReply()
                // Scrolling to the middle created a small bump in the timeline
                // Using top, which is bottom in the reversed timeline helps with rendering
                // in full long messages and images
                if let lineIndex = timelineItemsIDs.firstIndex(of: UnreadFrom.lineID),
                   timelineItemsIDs[safe: lineIndex - 1] == kvPair.key,
                   let lineIndexPath = dataSource?.indexPath(for: UnreadFrom.lineID) {
                    // Leveragers: show the line, as the message below it can be taller than the screen.
                    tableView.scrollToRow(at: lineIndexPath, at: .middle, animated: animated)
                } else {
                    tableView.scrollToRow(at: indexPath, at: .top, animated: animated)
                }
                coordinator.send(viewAction: .scrolledToFocussedItem)
                // Ensure VoiceOver focus happens after the scroll animation (if any)
                DispatchQueue.main.asyncAfter(deadline: .now() + (animated ? 0.5 : 0.0)) {
                    if let cell = self.tableView.cellForRow(at: indexPath) {
                        UIAccessibility.post(notification: .layoutChanged, argument: cell)
                    }
                }
            }
        }
    }
    
    /// Checks whether or not pagination is needed in either direction and requests one if so.
    ///
    /// **Note:** Prefer not to call this directly, instead using ``paginatePublisher`` to throttle requests.
    private func paginateIfNeeded() {
        guard !hasPendingItems else { return }
        
        if paginationState.backward == .idle,
           tableView.contentOffset.y > tableView.contentSize.height - tableView.visibleSize.height * 2.0 {
            coordinator.send(viewAction: .paginateBackwards)
        }
        if !isLive,
           paginationState.forward == .idle,
           tableView.contentOffset.y - newestContentOffset < tableView.visibleSize.height {
            coordinator.send(viewAction: .paginateForwards)
        }
    }
    
    /// Updates the `isReadMarkerVisible` binding based on whether the read marker is currently
    /// on screen or below the viewport (already scrolled past).
    ///
    /// In the flipped table view, "above the viewport" means a higher index path. The marker is
    /// considered "visible or below" iff its index path ≤ the maximum visible index path.
    private func updateReadMarkerVisibility() {
        let isVisible: Bool = {
            guard let readMarkerUniqueID,
                  let readMarkerIndexPath = dataSource?.indexPath(for: readMarkerUniqueID),
                  let visibleIndexPaths = tableView.indexPathsForVisibleRows,
                  let maxVisibleIndexPath = visibleIndexPaths.max() else {
                return false
            }
            return readMarkerIndexPath <= maxVisibleIndexPath
        }()
        
        if isReadMarkerVisible != isVisible {
            isReadMarkerVisible = isVisible
        }
    }
    
    private func sendLastVisibleItemReadReceipt() {
        // Leveragers: the end of a reply isn't read as long as the screen may still stop at its start.
        guard !replyReading.isAwaitingUnread else { return }
        
        // Find the last visible timeline item and send a read receipt for it
        guard let visibleIndexPaths = tableView.indexPathsForVisibleRows else {
            return
        }
        
        // These are already in reverse order because the table view is flipped
        for indexPath in visibleIndexPaths {
            if let visibleItemUniqueID = dataSource?.itemIdentifier(for: indexPath),
               let visibleItemID = timelineItemsDictionary[visibleItemUniqueID]?.identifier {
                coordinator.send(viewAction: .sendReadReceiptIfNeeded(visibleItemID))
                return
            }
        }
    }
}

// MARK: - UITableViewDelegate

extension TimelineTableViewController: UITableViewDelegate {
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        paginatePublisher.send(())
        
        // Dispatch to fix runtime warning about making changes during a view update.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            
            let isScrolledToBottom = scrollView.contentOffset.y <= newestContentOffset
            
            // Only update the binding on changes to avoid needlessly recomputing the hierarchy when scrolling.
            if self.isScrolledToBottom != isScrolledToBottom {
                self.isScrolledToBottom = isScrolledToBottom
                if isScrolledToBottom, self.hasNewMessagesAtBottom {
                    self.hasNewMessagesAtBottom = false
                }
            }
            
            // Leveragers: the date is for the user looking for a message, not for the timeline stopping at a reply.
            if !isScrolledToBottom, replyReading.hold == nil {
                updateFloatingDate()
            }
            
            updateReadMarkerVisibility()
        }
        
        // We never want the table view to be fully at the bottom to allow the status bar tap to work properly
        if scrollView.contentOffset.y == newestContentOffset {
            scrollView.contentOffset.y = newestContentOffset - 1
        }
        
        let velocity = scrollView.panGestureRecognizer.velocity(in: scrollView.superview).y
        if velocity > scrollVelocityThreshold {
            scrollDirectionPublisher.send(.top)
        } else if velocity < -scrollVelocityThreshold {
            scrollDirectionPublisher.send(.bottom)
        }
    }
    
    func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
        scrollToOldestItem(animated: true)
        return false
    }
    
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        forgetReply()
        isDraggingScrollView = true
        scrollViewIsScrolling = true
    }
    
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        sendLastVisibleItemReadReceipt()
        
        isDraggingScrollView = false
        if !decelerate {
            scrollViewIsScrolling = false
        }
    }
    
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        sendLastVisibleItemReadReceipt()
        scrollViewIsScrolling = false
    }
    
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        replyReading.isReturningToNewest = false
        replyReading.isMovingToReply = false
        updateReplyPosition()
        sendLastVisibleItemReadReceipt()
    }
}

// MARK: - Keyboard

extension TimelineTableViewController: UIGestureRecognizerDelegate {
    @objc private func dismissKeyboard() {
        view.window?.endEditing(true)
    }
    
    // The links, reactions and long presses of the messages keep working alongside the tap.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }
}

// MARK: - Floating Date Badge

extension TimelineTableViewController {
    /// Computes the timestamp for the topmost visible timeline item
    /// and updates the floating date binding.
    func updateFloatingDate() {
        guard let date = newestVisibleDate() else {
            return
        }
        
        // Before updating it already schedule it's removal or the future.
        // The schedule needs to happen regardless of a value change
        // to extend the display duration of the floating date.
        scheduleFloatingDateHide()
        
        // Only update when the calendar day changes to avoid needless SwiftUI recomputation.
        if floatingDate.map({ !Calendar.current.isDate($0, inSameDayAs: date) }) ?? true {
            floatingDate = date
        }
    }
    
    /// Schedules the floating date badge to be hidden after a delay.
    func scheduleFloatingDateHide() {
        floatingDateHideWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.floatingDate = nil
        }
        floatingDateHideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: workItem)
    }
    
    /// Scrolls to the first (oldest) item on the same calendar day as the current floating date.
    private func scrollToFirstItemForCurrentDate() {
        guard let floatingDate else { return }
        // timelineItemsDictionary is ordered oldest-first; the first match is the earliest item for that day.
        for uniqueID in timelineItemsDictionary.keys {
            if let timestamp = timelineItemsDictionary[uniqueID]?.timestamp,
               Calendar.current.isDate(timestamp, inSameDayAs: floatingDate),
               let indexPath = dataSource?.indexPath(for: uniqueID) {
                forgetReply()
                // The table view is flipped, so .bottom aligns the cell to the visual top.
                tableView.scrollToRow(at: indexPath, at: .bottom, animated: true)
                return
            }
        }
    }
    
    /// Returns the timestamp of the newest visible timeline item.
    ///
    /// The table view is flipped, so the "newest" visible cell on screen is
    /// actually the *last* index path in `indexPathsForVisibleRows`.
    private func newestVisibleDate() -> Date? {
        guard let visibleIndexPaths = tableView.indexPathsForVisibleRows,
              !visibleIndexPaths.isEmpty else {
            return nil
        }
        
        // In a flipped table view the last index path is the topmost item on screen.
        let orderedPaths = visibleIndexPaths.reversed()
        
        // Walk from topmost downward and return the timestamp of the first item that has one.
        for indexPath in orderedPaths {
            if let uniqueID = dataSource?.itemIdentifier(for: indexPath),
               let timestamp = timelineItemsDictionary[uniqueID]?.timestamp {
                return timestamp
            }
        }
        
        return nil
    }
}

// MARK: - Leveragers: long replies

/// What the timeline knows of the reply being read, see ``ReplyStart``.
private struct ReplyReading {
    /// A message is held in place: the reply being read from its start, or what the user was reading higher up.
    struct Hold {
        let id: TimelineItemIdentifier.UniqueID
        /// From the first line of the message up to the top of the visible area.
        let distanceToTop: CGFloat
        /// The first line of the message within the table's content.
        var position: CGFloat
        var offset: CGFloat
        var visibleArea: VisibleArea
    }
    
    struct VisibleArea: Equatable {
        let size: CGSize
        let insets: UIEdgeInsets
        
        var height: CGFloat {
            size.height - insets.top - insets.bottom
        }
    }
    
    enum UnreadPhase {
        /// The room opens, waiting for its first messages to be on screen.
        case opening
        /// Waiting to know what was read already.
        case loading
        case settled
    }
    
    enum Update {
        case none
        /// Messages were missed, they appear at once until it's known which ones were read.
        case missedMessages
        /// The reply is too tall, the timeline moves to its start from where the newest item so far was on screen.
        case tallReply(previousNewestID: TimelineItemIdentifier.UniqueID?, screenPosition: CGFloat)
        /// The start of the unread messages wasn't loaded yet.
        case earlierStart
        /// Messages come below what's being read.
        case belowHeldMessage
        case ownMessage
        
        var canAnimateInsertion: Bool {
            switch self {
            case .none, .ownMessage: true
            case .missedMessages, .tallReply, .earlierStart, .belowHeldMessage: false
            }
        }
    }
    
    /// The space left above the reply.
    static let margin: CGFloat = 12
    /// How much of the screen the messages just before the reply (the question) may take.
    static let contextRatio: CGFloat = 0.25
    
    var messages: [ReplyStart.Message] = []
    /// The reply the timeline won't scroll past while it follows the newest messages.
    var start: ReplyStart?
    var hold: Hold?
    
    var unreadPhase = UnreadPhase.opening
    var unreadTask: Task<Void, Never>?
    /// The unread messages may start before the ones loaded so far.
    var mayStartEarlier = false
    
    var isAway = false
    var departureDate: Date?
    var returnDate = Date.now
    
    var isUpdatingRows = false
    var isPlacingReply = false
    var isMovingToReply = false
    var isReturningToNewest = false
    
    var isAwaitingUnread: Bool {
        unreadPhase != .settled
    }
}

private extension TimelineTableViewController {
    /// Replies are only held in a room, not in its threads or around an older message.
    var canHoldReplies: Bool {
        isLive && coordinator.context.viewState.timelineKind == .live
    }
    
    var isFollowingNewest: Bool {
        replyReading.hold == nil && (tableView.contentOffset.y <= newestContentOffset || replyReading.isReturningToNewest)
    }
    
    var visibleArea: ReplyReading.VisibleArea {
        .init(size: tableView.bounds.size, insets: tableView.contentInset)
    }
    
    /// The user takes over, or the timeline goes somewhere else: nothing moves on its own any more.
    func forgetReply() {
        replyReading.start = nil
        replyReading.hold = nil
        replyReading.unreadTask?.cancel()
        replyReading.unreadPhase = .settled
        replyReading.mayStartEarlier = false
        replyReading.isMovingToReply = false
        replyReading.isReturningToNewest = false
    }
    
    func updatePresence() {
        if isCovered || hasLeftApp {
            // Leaving the app from a screen over the conversation: it was already left.
            guard !replyReading.isAway else { return }
            replyReading.isAway = true
            replyReading.departureDate = .now
        } else {
            userDidReturn()
            sendLastVisibleItemReadReceipt()
        }
    }
    
    func userDidReturn() {
        guard replyReading.isAway else { return }
        replyReading.isAway = false
        replyReading.returnDate = .now
        if case .loading = replyReading.unreadPhase {
            loadUnreadStart()
        }
    }
    
    // MARK: Choosing the start
    
    /// Updates the reply to stop at with the messages about to be shown.
    func updateReplyStart() -> ReplyReading.Update {
        let previousMessages = replyReading.messages
        // The first items of a room come as a switch too.
        guard canHoldReplies, !isSwitchingTimelines || replyReading.unreadPhase == .opening else {
            replyReading.messages = []
            forgetReply()
            return .none
        }
        
        let messages = timelineItemsDictionary.values.compactMap(ReplyStart.Message.init)
        replyReading.messages = messages
        
        if case .opening = replyReading.unreadPhase {
            return .none
        }
        guard !previousMessages.isEmpty, !messages.isEmpty else { return .none }
        
        let previousIDs = Set(previousMessages.map(\.id))
        let previousEventIDs = Set(previousMessages.compactMap(\.eventID))
        let latestKnownIndex = messages.lastIndex { previousIDs.contains($0.id) || $0.eventID.map(previousEventIDs.contains) == true }
        let newMessages = messages.suffix(from: latestKnownIndex.map { $0 + 1 } ?? 0)
        
        guard !newMessages.isEmpty else {
            return updateEarlierStart() ? .earlierStart : replyReading.hold == nil ? .none : .belowHeldMessage
        }
        replyReading.mayStartEarlier = false
        
        if newMessages.contains(where: { $0.isOwn && $0.eventID == nil }) {
            let wasFollowingNewest = isFollowingNewest
            forgetReply()
            return wasFollowingNewest ? .none : .ownMessage
        }
        guard isFollowingNewest else {
            holdVisibleMessage()
            return replyReading.hold == nil ? .none : .belowHeldMessage
        }
        
        if latestKnownIndex == nil, let latestSeen = previousMessages.last {
            // The timeline was reset, what was on screen isn't new.
            replyReading.departureDate = max(replyReading.departureDate ?? .distantPast, latestSeen.date.addingTimeInterval(0.001))
        }
        
        let wereMissed = replyReading.isAway || latestKnownIndex == nil || newMessages.contains { !$0.isOwn && $0.date < replyReading.returnDate }
        if wereMissed || replyReading.unreadPhase == .loading {
            loadUnreadStart()
            return .missedMessages
        }
        
        replyReading.start = newMessages.reduce(replyReading.start) { ReplyStart.next(after: $0, message: $1) }
        guard isReplyTallerThanScreen() else { return .none }
        return .tallReply(previousNewestID: dataSource?.snapshot().mainItemIdentifiers.first,
                          screenPosition: tableView.rect(forSection: 0).maxY - tableView.contentOffset.y)
    }
    
    /// Older messages were loaded while the room opens, the unread ones may start there.
    func updateEarlierStart() -> Bool {
        guard replyReading.mayStartEarlier, let start = openingStart(), start.id != replyReading.start?.id else { return false }
        replyReading.start = start
        replyReading.hold = nil
        return true
    }
    
    func openingStart() -> ReplyStart? {
        guard let receipt = coordinator.context.viewState.readReceipt else { return nil }
        let start = ReplyStart.unread(in: replyReading.messages, receipt: receipt)
        replyReading.mayStartEarlier = start != nil && start?.id == replyReading.messages.first?.id
        return start
    }
    
    /// Finds where to start reading once the app is in front and has caught up with the server.
    func loadUnreadStart() {
        replyReading.unreadTask?.cancel()
        replyReading.unreadPhase = .loading
        guard !replyReading.isAway, let loadReadReceipt = coordinator.context.viewState.readReceiptLoader else { return }
        
        replyReading.unreadTask = Task { [weak self] in
            let latestReceipt = await loadReadReceipt()
            guard !Task.isCancelled, let self else { return }
            replyReading.unreadPhase = .settled
            
            // A receipt sent since then is ours, it doesn't tell what was read before.
            let receipt = latestReceipt.flatMap { $0.date < replyReading.returnDate ? $0 : nil } ?? coordinator.context.viewState.readReceipt
            if isFollowingNewest, receipt != nil || replyReading.departureDate != nil {
                replyReading.start = ReplyStart.unread(in: replyReading.messages, receipt: receipt, since: replyReading.departureDate)
                placeReply()
            }
            sendLastVisibleItemReadReceipt()
        }
    }
    
    // MARK: Holding the reply
    
    /// Whether the reply won't fit on screen once the new items are shown, from the real heights of its rows.
    func isReplyTallerThanScreen() -> Bool {
        guard let start = replyReading.start, visibleArea.height > 0, tableView.numberOfSections > 0 else { return false }
        
        var height = tableView.rect(forSection: 0).height + ReplyReading.margin
        for id in timelineItemsIDs {
            if let indexPath = dataSource?.indexPath(for: id) {
                height += tableView.rectForRow(at: indexPath).height
            } else if let viewState = timelineItemsDictionary[id] {
                let cell = UITableViewCell()
                cell.contentConfiguration = contentConfiguration(for: viewState)
                height += cell.systemLayoutSizeFitting(CGSize(width: tableView.bounds.width, height: 0),
                                                       withHorizontalFittingPriority: .required,
                                                       verticalFittingPriority: .fittingSizeLevel).height
            }
            if height > visibleArea.height {
                return true
            }
            if id == start.id {
                break
            }
        }
        return false
    }
    
    /// Moves the timeline as needed once the new items are in the table.
    func finishReplyUpdate(_ update: ReplyReading.Update) {
        switch update {
        case .none, .missedMessages:
            break
        case .ownMessage:
            scrollToNewestItem(animated: true)
        case .earlierStart:
            placeReply()
        case .belowHeldMessage:
            // Lands right away when the timeline was still moving to the reply.
            replyReading.isMovingToReply = false
            tableView.layoutIfNeeded()
            updateReplyPosition()
        case .tallReply(let previousNewestID, let screenPosition):
            replyReading.isReturningToNewest = false
            placeReply()
            
            guard let hold = replyReading.hold, view.window != nil, !UIAccessibility.isReduceMotionEnabled,
                  let previousNewestID, let indexPath = dataSource?.indexPath(for: previousNewestID) else { return }
            // The messages move up from where they were, straight to the start of the reply.
            let previousOffset = min(tableView.rectForRow(at: indexPath).minY - screenPosition, maximumContentOffset)
            guard abs(previousOffset - hold.offset) > 1 else { return }
            replyReading.isMovingToReply = true
            tableView.contentOffset.y = previousOffset
            tableView.layoutIfNeeded()
            tableView.setContentOffset(CGPoint(x: 0, y: hold.offset), animated: true)
        }
    }
    
    /// Applies the rule again whenever the rows or the visible area change.
    func updateReplyPosition() {
        guard !replyReading.isPlacingReply, !replyReading.isUpdatingRows, !replyReading.isMovingToReply, !isDraggingScrollView else { return }
        
        if case .opening = replyReading.unreadPhase {
            openAtUnreadStart()
        } else if replyReading.hold != nil {
            keepMessageInPlace()
        } else if replyReading.start != nil, !replyReading.isReturningToNewest, isFollowingNewest {
            placeReply()
        }
    }
    
    func openAtUnreadStart() {
        guard canHoldReplies, focussedEvent == nil else {
            replyReading.unreadPhase = .settled
            return
        }
        guard hasAppearedOnce, visibleArea.height > 0, !replyReading.messages.isEmpty else { return }
        
        if coordinator.context.viewState.readReceipt != nil {
            replyReading.unreadPhase = .settled
            replyReading.start = openingStart()
            placeReply()
            sendLastVisibleItemReadReceipt()
        } else {
            loadUnreadStart()
        }
    }
    
    /// Stops at the start of the reply, or at the newest message when everything from there fits.
    func placeReply() {
        guard let start = replyReading.start, visibleArea.height > 0, let indexPath = dataSource?.indexPath(for: start.id) else { return }
        replyReading.isPlacingReply = true
        defer { replyReading.isPlacingReply = false }
        
        // The rows get their real height as they come on screen, so the offset takes a few passes.
        for _ in 0..<10 {
            tableView.layoutIfNeeded()
            let position = tableView.rectForRow(at: indexPath).maxY
            guard position + ReplyReading.margin > visibleArea.height else {
                replyReading.hold = nil
                tableView.contentOffset.y = newestContentOffset - 1
                return
            }
            
            let top = contextPosition(above: indexPath) + ReplyReading.margin
            let offset = min(top - visibleArea.size.height + visibleArea.insets.bottom, maximumContentOffset)
            let isSettled = abs(tableView.contentOffset.y - offset) < 0.5
            replyReading.hold = .init(id: start.id,
                                      distanceToTop: offset + visibleArea.size.height - visibleArea.insets.bottom - position,
                                      position: position,
                                      offset: offset,
                                      visibleArea: visibleArea)
            if isSettled {
                return
            }
            tableView.contentOffset.y = offset
        }
    }
    
    /// The top of the whole messages just before the reply that are short enough to stay on screen with it.
    func contextPosition(above indexPath: IndexPath) -> CGFloat {
        let start = tableView.rectForRow(at: indexPath).maxY
        var position = start
        for row in (indexPath.row + 1)..<max(tableView.numberOfRows(inSection: indexPath.section), indexPath.row + 1) {
            let rowPosition = tableView.rectForRow(at: IndexPath(row: row, section: indexPath.section)).maxY
            guard rowPosition - start <= visibleArea.height * ReplyReading.contextRatio else { break }
            position = rowPosition
        }
        return position
    }
    
    /// Holds the first message that starts on screen when messages arrive while the user reads higher up.
    func holdVisibleMessage() {
        // Leaves the inertia of a scroll alone.
        guard replyReading.hold == nil, !scrollViewIsScrolling else { return }
        
        let top = tableView.contentOffset.y + visibleArea.size.height - visibleArea.insets.bottom
        let positions = (tableView.indexPathsForVisibleRows ?? []).filter { $0.section == 1 }.map { ($0, tableView.rectForRow(at: $0).maxY) }
        guard let (indexPath, position) = positions.last(where: { $0.1 <= top }) ?? positions.last,
              let id = dataSource?.itemIdentifier(for: indexPath) else { return }
        replyReading.hold = .init(id: id, distanceToTop: top - position, position: position, offset: tableView.contentOffset.y, visibleArea: visibleArea)
    }
    
    func keepMessageInPlace() {
        guard let id = replyReading.hold?.id, let indexPath = dataSource?.indexPath(for: id) else { return }
        replyReading.isPlacingReply = true
        defer { replyReading.isPlacingReply = false }
        
        for _ in 0..<10 {
            guard var hold = replyReading.hold else { return }
            let position = tableView.rectForRow(at: indexPath).maxY
            guard position != hold.position || visibleArea != hold.visibleArea else {
                // Something else scrolled, such as VoiceOver following its focus.
                if abs(tableView.contentOffset.y - hold.offset) > 1 {
                    forgetReply()
                }
                return
            }
            
            let offset = position + hold.distanceToTop - visibleArea.size.height + visibleArea.insets.bottom
            guard offset > newestContentOffset else {
                replyReading.hold = nil
                tableView.contentOffset.y = newestContentOffset - 1
                return
            }
            hold.position = position
            hold.offset = offset
            hold.visibleArea = visibleArea
            replyReading.hold = hold
            tableView.contentOffset.y = offset
            tableView.layoutIfNeeded()
        }
    }
    
    var maximumContentOffset: CGFloat {
        max(tableView.contentSize.height + tableView.contentInset.bottom - tableView.bounds.height, newestContentOffset - 1)
    }
}

// MARK: - Layout

extension TimelineTableViewController {
    /// The sections of the table view used in the diffable data source.
    nonisolated enum TimelineSection {
        case main
        case typingIndicator
    }
    
    /// A representation of the table's layout based on a particular item.
    private struct Layout {
        let id: TimelineItemIdentifier
        let frame: CGRect
    }
    
    /// The current layout of the table, based on the newest timeline item.
    private func snapshotLayout() -> Layout? {
        guard let newestItemID = newestVisibleItemID(),
              let newestCellFrame = cellFrame(for: newestItemID.uniqueID) else {
            return nil
        }
        return Layout(id: newestItemID, frame: newestCellFrame)
    }
    
    /// Restores the timeline's layout from an old snapshot.
    private func restoreLayout(_ layout: Layout) {
        if let indexPath = dataSource?.indexPath(for: layout.id.uniqueID) {
            // Scroll the item into view.
            tableView.scrollToRow(at: indexPath, at: .top, animated: false)
            
            // Remove any unwanted offset that was added by scrollToRow.
            if let frame = cellFrame(for: layout.id.uniqueID) {
                let deltaY = frame.maxY - layout.frame.maxY
                if deltaY != 0 {
                    tableView.contentOffset.y -= deltaY
                }
            }
        }
    }
    
    /// Returns the frame of the cell for a particular timeline item.
    private func cellFrame(for uniqueID: TimelineItemIdentifier.UniqueID) -> CGRect? {
        guard let timelineCell = tableView.visibleCells.first(where: { ($0 as? TimelineItemCell)?.item?.identifier.uniqueID == uniqueID }) else {
            return nil
        }
        
        return tableView.convert(timelineCell.frame, to: tableView.superview)
    }
    
    /// The item ID of the newest visible item in the timeline.
    private func newestVisibleItemID() -> TimelineItemIdentifier? {
        guard let timelineCell = tableView.visibleCells.first(where: {
            guard let cell = $0 as? TimelineItemCell else { return false }
            return !(cell.item?.type is PaginationIndicatorRoomTimelineItem)
        }) else {
            return nil
        }
        return (timelineCell as? TimelineItemCell)?.item?.identifier
    }
}

private extension NSDiffableDataSourceSnapshot<TimelineTableViewController.TimelineSection, TimelineItemIdentifier.UniqueID> {
    var mainItemIdentifiers: [TimelineItemIdentifier.UniqueID] {
        guard sectionIdentifiers.contains(.main) else { return [] }
        return itemIdentifiers(inSection: .main)
    }
}
