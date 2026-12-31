//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Foundation

nonisolated enum AudioRecorderError: Error, Equatable {
    case unsupportedAudioFormat
    case audioSessionFailure
    case audioEngineFailure
    case audioFileCreationFailure
    case missingRecording
    case recordingCancelled
    case recordPermissionNotGranted
}

nonisolated enum AudioRecorderAction {
    case didStartRecording
    case didStopRecording
    case didFailWithError(error: AudioRecorderError)
}

nonisolated protocol AudioRecorderProtocol: AnyObject, Sendable {
    var actions: AnyPublisher<AudioRecorderAction, Never> { get }
    var currentTime: TimeInterval { get }
    var isRecording: Bool { get }
    /// Where the recording starts. Use ``joinedRecording()`` to read all of it.
    var audioFileURL: URL? { get }
    /// How loud the recording is over time, see ``VoiceLevels``.
    var levels: [Float] { get }
    
    func record(audioFileURL: URL) async
    /// Closes the microphone. The recording can then be resumed.
    func stopRecording() async
    func resumeRecording() async
    func deleteRecording() async
    /// The file with the whole recording, whose parts are put together if it was resumed.
    func joinedRecording() async throws -> URL
}

// sourcery: AutoMockable
extension AudioRecorderProtocol { }
