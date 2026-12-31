//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import SwiftUI
import Testing

@Suite(.serialized) // One window at a time: several at once aren't all drawn.
@MainActor
struct CoveredEnvironmentTests {
    enum Cover: CaseIterable {
        case pushedScreen, stackSheet, splitSheet, tabSheet, overlay
    }
    
    private let rootCoordinator = NavigationRootCoordinator()
    private let tabCoordinator = NavigationTabCoordinator<Int>()
    private let splitCoordinator = NavigationSplitCoordinator(placeholderCoordinator: BlankCoordinator())
    private let stackCoordinator: NavigationStackCoordinator
    private let screen = ProbeCoordinator()
    
    init() {
        stackCoordinator = NavigationStackCoordinator(navigationSplitCoordinator: splitCoordinator)
    }
    
    @Test("The screen knows when something covers it, and when it's back")
    func cover() async throws {
        let windowScene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: windowScene)
        defer { window.isHidden = true }
        
        stackCoordinator.setRootCoordinator(screen, animated: false)
        splitCoordinator.setSidebarCoordinator(BlankCoordinator())
        splitCoordinator.setDetailCoordinator(stackCoordinator, animated: false)
        tabCoordinator.setTabs([.init(coordinator: splitCoordinator, details: .init(tag: 0, title: "", icon: \.chat, selectedIcon: \.chatSolid))])
        rootCoordinator.setRootCoordinator(tabCoordinator, animated: false)
        
        let deferredVisible = deferFulfillment(screen.isCovered) { $0 == false }
        window.rootViewController = UIHostingController(rootView: rootCoordinator.toPresentable())
        window.makeKeyAndVisible()
        try await deferredVisible.fulfill()
        
        // One window for all: several at once aren't all drawn.
        for cover in Cover.allCases {
            let deferredCovered = deferFulfillment(screen.isCovered, message: "\(cover)") { $0 == true }
            try await setCovered(true, by: cover)
            try await deferredCovered.fulfill()
            
            let deferredBack = deferFulfillment(screen.isCovered, message: "\(cover)") { $0 == false }
            try await setCovered(false, by: cover)
            try await deferredBack.fulfill()
        }
    }
    
    @Test("On iPad, a document covers the conversation only when it isn't beside it")
    func documentMode() async throws {
        let item = FileRoomTimelineItem(id: .randomEvent, timestamp: .mock, isOutgoing: false, isEditable: false, canBeRepliedTo: true, sender: .init(id: "@alice:server.com"),
                                        content: .init(filename: "File.pdf", source: try? .init(url: .mockMXCFile, mimeType: "document/pdf"), fileSize: 1, thumbnailSource: nil, contentType: .pdf))
        let timelineViewModel = TimelineViewModel.mock(timelineController: TimelineControllerMock(.init(timelineItems: [item])))
        let roomViewModel = RoomScreenViewModel.mock(roomProxyMock: JoinedRoomProxyMock(.init(id: "!room:server.com")))
        let composerViewModel = ComposerToolbarViewModel.mock()
        roomViewModel.displayMediaPreview(TimelineMediaPreviewViewModel(initialItem: item,
                                                                        timelineViewModel: timelineViewModel,
                                                                        mediaProvider: MediaProviderMock(.init()),
                                                                        photoLibraryManager: PhotoLibraryManagerMock(.init()),
                                                                        userIndicatorController: UserIndicatorControllerMock(),
                                                                        appMediator: AppMediatorMock(.init())))
        
        let windowScene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: windowScene)
        defer { window.isHidden = true }
        window.rootViewController = UIHostingController(rootView: ElementNavigationStack {
            RoomScreen(context: roomViewModel.context, timelineContext: timelineViewModel.context, composerToolbar: ComposerToolbar(context: composerViewModel.context))
        }
        .environment(\.hidesSidebar) { _ in })
        
        // Too narrow for both, the document takes the whole width.
        let deferredCovered = deferFulfillment(timelineViewModel.context.$viewState, message: "Whole width") { $0.isCovered }
        window.frame = CGRect(x: 0, y: 0, width: 600, height: 768)
        window.makeKeyAndVisible()
        try await deferredCovered.fulfill()
        
        let deferredBeside = deferFulfillment(timelineViewModel.context.$viewState, message: "Beside") { !$0.isCovered }
        window.frame.size.width = 1024
        try await deferredBeside.fulfill()
    }
    
    @Test("The side panel covers the conversation while it's open, also when the screen leaves for another room")
    func sidePanel() async throws {
        let sidePanel = NavigationSidePanel()
        let timelineViewModel = TimelineViewModel.mock(timelineController: TimelineControllerMock(.init()))
        let roomViewModel = RoomScreenViewModel.mock(roomProxyMock: JoinedRoomProxyMock(.init(id: "!room:server.com")))
        let composerViewModel = ComposerToolbarViewModel.mock()
        let screen = { (sidePanel: NavigationSidePanel?) in
            ElementNavigationStack {
                RoomScreen(context: roomViewModel.context, timelineContext: timelineViewModel.context, composerToolbar: ComposerToolbar(context: composerViewModel.context))
                    .environment(\.sidePanel, sidePanel)
            }
        }
        
        let window = try UIWindow(windowScene: #require(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        defer { window.isHidden = true }
        let controller = UIHostingController(rootView: screen(sidePanel))
        let deferredCovered = deferFulfillment(timelineViewModel.context.$viewState, message: "Open") { $0.isCovered }
        window.rootViewController = controller
        window.makeKeyAndVisible()
        try await deferredCovered.fulfill()
        
        let deferredBack = deferFulfillment(timelineViewModel.context.$viewState, message: "Closed") { !$0.isCovered }
        sidePanel.close()
        try await deferredBack.fulfill()
        
        let deferredCoveredAgain = deferFulfillment(timelineViewModel.context.$viewState, message: "Open again") { $0.isCovered }
        sidePanel.open()
        try await deferredCoveredAgain.fulfill()
        
        // Only the detail's current screen has the panel.
        let deferredLeft = deferFailure(timelineViewModel.context.$viewState, timeout: .seconds(1), message: "Leaving") { !$0.isCovered }
        controller.rootView = screen(nil)
        try await deferredLeft.fulfill()
    }
    
    private func setCovered(_ isCovered: Bool, by cover: Cover) async throws {
        // SwiftUI skips onChange for a value that changes again in the same frame.
        try await Task.sleep(for: .milliseconds(100))
        
        let coordinator = isCovered ? BlankCoordinator() : nil
        switch cover {
        case .pushedScreen:
            if let coordinator {
                stackCoordinator.push(coordinator, animated: false)
            } else {
                stackCoordinator.pop(animated: false)
            }
        case .stackSheet:
            stackCoordinator.setSheetCoordinator(coordinator, animated: false)
        case .splitSheet:
            splitCoordinator.setSheetCoordinator(coordinator, animated: false)
        case .tabSheet:
            tabCoordinator.setSheetCoordinator(coordinator, animated: false)
        case .overlay:
            if let coordinator {
                rootCoordinator.setOverlayCoordinator(coordinator, animated: false)
            }
            rootCoordinator.setOverlayPresentationMode(isCovered ? .fullScreen : .minimized, animated: false)
        }
    }
}

private class BlankCoordinator: CoordinatorProtocol { }

private class ProbeCoordinator: CoordinatorProtocol {
    let isCovered = CurrentValueSubject<Bool?, Never>(nil)
    
    func toPresentable() -> AnyView {
        AnyView(Probe(subject: isCovered))
    }
    
    private struct Probe: View {
        @Environment(\.isCovered) private var isCovered
        let subject: CurrentValueSubject<Bool?, Never>
        
        var body: some View {
            Color.clear.onChange(of: isCovered, initial: true) { subject.send($1) }
        }
    }
}
