//
// Copyright 2026 Leveragers.
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import MatrixRustSDK
import MatrixRustSDKMocks
import Synchronization
import Testing

@MainActor
struct RecoverySetupCheckTests {
    private static let defaultKey = "account_data/m.secret_storage.default_key"
    private static let backup = "room_keys/version"
    
    init() {
        FakeServer.reset()
    }
    
    // MARK: - The rule
    
    @Test("No recovery key was ever made and the backup is missing, empty, or its key is here: unfinished")
    func unfinished() async throws {
        #expect(try await status(.unknown) == .unfinished(emptyBackupVersion: nil))
        #expect(try await status(.enabled) == .unfinished(emptyBackupVersion: nil))
        
        FakeServer.reset([Self.backup: (200, #"{"version":"7","count":0,"etag":"0"}"#)])
        #expect(try await status(.unknown) == .unfinished(emptyBackupVersion: "7"))
        #expect(try await status(.enabled) == .unfinished(emptyBackupVersion: nil))
        
        // "Reset identity" leaves an empty default key.
        FakeServer.reset([Self.defaultKey: (200, "{}")])
        #expect(try await status(.unknown) == .unfinished(emptyBackupVersion: nil))
    }
    
    @Test("A backup with messages whose key isn't here is never replaced")
    func backupWithMessages() async throws {
        FakeServer.reset([Self.backup: (200, #"{"version":"7","count":1,"etag":"1"}"#)])
        #expect(try await status(.unknown) == .finished)
    }
    
    @Test("A recovery key exists: finished")
    func existingKey() async throws {
        FakeServer.reset([Self.defaultKey: (200, #"{"key":"abc"}"#)])
        #expect(try await status(.unknown) == .finished)
    }
    
    @Test("Backup or recovery turned off by hand is respected", arguments: [("m.key_backup", #"{"enabled":false}"#),
                                                                            ("m.org.matrix.custom.backup_disabled", #"{"disabled":true}"#),
                                                                            ("io.element.recovery", #"{"enabled":false}"#)])
    func turnedOffByHand(type: String, content: String) async throws {
        FakeServer.reset(["account_data/\(type)": (200, content)])
        #expect(try await status(.unknown) == .finished)
        #expect(try await status(.enabled) == .finished)
    }
    
    @Test("Any doubt is an error", arguments: [("account_data/m.secret_storage.default_key", 500, "{}"),
                                               ("account_data/m.secret_storage.default_key", 200, "<html>"),
                                               ("account_data/m.secret_storage.default_key", 404, "<html>"),
                                               ("account_data/m.secret_storage.default_key", 401, #"{"errcode":"M_UNKNOWN_TOKEN"}"#),
                                               ("account_data/m.key_backup", 502, ""),
                                               ("account_data/m.key_backup", 200, #"{"enabled":"no"}"#),
                                               ("account_data/io.element.recovery", 429, "{}"),
                                               ("room_keys/version", 200, #"{"version":"7"}"#),
                                               ("room_keys/version", 404, "{}"),
                                               ("room_keys/version", 503, "{}")])
    func doubt(path: String, status: Int, content: String) async {
        FakeServer.reset([path: (status, content)])
        await #expect(throws: (any Error).self) { try await self.status(.unknown) }
    }
    
    @Test("While the SDK changes the backup, nothing is decided", arguments: [BackupState.creating, .enabling, .disabling])
    func changingBackup(state: BackupState) async {
        await #expect(throws: RecoverySetupCheck.CheckError.self) { try await status(state) }
    }
    
    // MARK: - From the secure backup controller
    
    @Test("Two openings in a row after a cut create a single key")
    func twoOpenings() async {
        let encryption = makeEncryption(backupState: .enabled)
        let controller = SecureBackupController(encryption: encryption, recoverySetupCheck: check)
        
        #expect(await isSuccess(controller.finishRecoverySetup()))
        #expect(encryption.enableRecoveryWaitForBackupsToUploadKeyProgressListenerCallsCount == 1)
        #expect(await isSuccess(controller.finishRecoverySetup()))
        #expect(encryption.enableRecoveryWaitForBackupsToUploadKeyProgressListenerCallsCount == 1)
        #expect(!FakeServer.requests.contains { $0.hasPrefix("DELETE") })
    }
    
    @Test("An empty backup whose key was lost is deleted before the key is made")
    func emptyBackup() async {
        FakeServer.reset([Self.backup: (200, #"{"version":"7","count":0,"etag":"0"}"#), "room_keys/version/7": (200, "{}")])
        let encryption = makeEncryption(backupState: .unknown)
        
        #expect(await isSuccess(SecureBackupController(encryption: encryption, recoverySetupCheck: check).finishRecoverySetup()))
        #expect(FakeServer.requests.last == "DELETE /_matrix/client/v3/room_keys/version/7")
        #expect(encryption.enableRecoveryWaitForBackupsToUploadKeyProgressListenerCallsCount == 1)
    }
    
    @Test("A backup with messages and no key here: nothing moves")
    func backupWithMessagesLeftAlone() async {
        FakeServer.reset([Self.backup: (200, #"{"version":"7","count":12,"etag":"1"}"#)])
        let encryption = makeEncryption(backupState: .unknown)
        
        #expect(await isSuccess(SecureBackupController(encryption: encryption, recoverySetupCheck: check).finishRecoverySetup()))
        #expect(!encryption.enableRecoveryWaitForBackupsToUploadKeyProgressListenerCalled)
        #expect(!FakeServer.requests.contains { $0.hasPrefix("DELETE") })
    }
    
    @Test("The server can't be read, or refuses to delete the empty backup: nothing is made, and it is a failure", arguments: [500, 200])
    func failure(backupStatus: Int) async {
        FakeServer.reset([Self.backup: (backupStatus, #"{"version":"7","count":0}"#), "room_keys/version/7": (500, "{}")])
        let encryption = makeEncryption(backupState: .unknown)
        
        #expect(await !isSuccess(SecureBackupController(encryption: encryption, recoverySetupCheck: check).finishRecoverySetup()))
        #expect(!encryption.enableRecoveryWaitForBackupsToUploadKeyProgressListenerCalled)
    }
    
    // MARK: - Helpers
    
    private var check: RecoverySetupCheck {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        return RecoverySetupCheck(requests: .init(homeserverURL: "https://chat.example.com/",
                                                  userID: "@camille:example.com",
                                                  accessToken: { "token" },
                                                  session: URLSession(configuration: configuration)))
    }
    
    private func status(_ backupState: BackupState) async throws -> RecoverySetupCheck.Status {
        try await check.status(backupState: backupState)
    }
    
    private func makeEncryption(backupState: BackupState) -> EncryptionSDKMock {
        let encryption = EncryptionSDKMock()
        encryption.backupStateListenerListenerReturnValue = TaskHandleSDKMock()
        encryption.recoveryStateListenerListenerReturnValue = TaskHandleSDKMock()
        encryption.backupStateReturnValue = backupState
        encryption.enableRecoveryWaitForBackupsToUploadKeyProgressListenerClosure = { _, _, _ in
            FakeServer.answer(Self.defaultKey, with: (200, #"{"key":"new"}"#))
            return "EsTc"
        }
        return encryption
    }
    
    private func isSuccess(_ result: Result<Void, SecureBackupControllerError>) -> Bool {
        if case .success = result {
            true
        } else {
            false
        }
    }
}

/// A fake homeserver: answers by the end of the path, "not found" by default, and records the requests.
private nonisolated class FakeServer: URLProtocol {
    private nonisolated struct State: Sendable {
        var answers: [String: (Int, String)] = [:]
        var requests: [String] = []
    }
    
    private static let state = Mutex(State())
    
    static var requests: [String] {
        state.withLock { $0.requests }
    }
    
    static func reset(_ answers: [String: (Int, String)] = [:]) {
        state.withLock { $0 = State(answers: answers) }
    }
    
    static func answer(_ path: String, with answer: (Int, String)) {
        state.withLock { $0.answers[path] = answer }
    }
    
    override static func canInit(with request: URLRequest) -> Bool {
        true
    }
    
    override static func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }
    
    override func startLoading() {
        guard let url = request.url else { return }
        let method = request.httpMethod ?? "GET"
        let (status, body) = Self.state.withLock { state in
            state.requests.append("\(method) \(url.path())")
            return state.answers.first { url.path().hasSuffix("/" + $0.key) }?.value ?? (404, #"{"errcode":"M_NOT_FOUND"}"#)
        }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    
    override func stopLoading() { }
}
