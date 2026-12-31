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
