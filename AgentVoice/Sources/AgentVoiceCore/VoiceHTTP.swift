import Foundation

public typealias VoiceFetch = @Sendable (URLRequest) async throws -> (Data, URLResponse)

public enum VoiceRequestError: Error, Equatable, Sendable {
    case noNetwork
    case forbidden
    case server(status: Int)
    case badResponse
    
    public var message: String {
        switch self {
        case .noNetwork: return tr("Pas de connexion au serveur", "No connection to the server", "Sin conexión con el servidor")
        case .forbidden: return tr("Ce compte n'a pas accès aux agents.", "This account has no access to the agents.", "Esta cuenta no tiene acceso a los agentes.")
        case .server, .badResponse: return tr("Le serveur n'a pas répondu correctement.", "The server didn't answer properly.", "El servidor no respondió correctamente.")
        }
    }
}

/// Follows no redirect, which is then an answer like another: what is sent stays on the host that was checked.
class RedirectRefusingDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

public enum VoiceHTTP {
    public static let urlSessionFetch: VoiceFetch = { try await URLSession.shared.data(for: $0, delegate: RedirectRefusingDelegate()) }
    
    static func request(_ url: URL, method: String = "GET", timeout: TimeInterval = 8) -> URLRequest {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.httpMethod = method
        return req
    }
    
    static func authorized(_ request: URLRequest, token: String) -> URLRequest {
        var req = request
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return req
    }
    
    /// Sends the request with the person's token. Refused (401), it is sent once more with a new one, never again.
    static func send(_ request: URLRequest, with tokens: VoiceAccessTokenProviding, fetch: VoiceFetch,
                     canRetry: Bool = true) async throws -> (Data, URLResponse) {
        let token = try await tokens.accessToken()
        let answer = try await fetch(authorized(request, token: token))
        guard (answer.1 as? HTTPURLResponse)?.statusCode == 401 else { return answer }
        await tokens.tokenRejected(token)
        return canRetry ? try await send(request, with: tokens, fetch: fetch, canRetry: false) : answer
    }
    
    public static func error(forStatus status: Int) -> VoiceRequestError? {
        switch status {
        case 200..<300: return nil
        case 401, 403: return .forbidden
        default: return .server(status: status)
        }
    }
    
    public static func error(for error: Error) -> VoiceRequestError {
        if let e = error as? VoiceRequestError {
            return e
        }
        if error is URLError {
            return .noNetwork
        }
        return .noNetwork
    }
    
    static func load(_ request: URLRequest, with tokens: VoiceAccessTokenProviding, fetch: VoiceFetch) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await send(request, with: tokens, fetch: fetch)
        } catch is CancellationError {
            throw CancellationError()
        } catch let e as URLError where e.code == .cancelled {
            throw CancellationError()
        } catch {
            throw Self.error(for: error)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if let e = Self.error(forStatus: status) {
            throw e
        }
        return data
    }
    
    static func multipartBody(boundary: String, fileName: String, mimeType: String, data: Data) -> Data {
        var body = Data()
        func append(_ s: String) {
            body.append(Data(s.utf8))
        }
        let safeName = fileName.replacingOccurrences(of: "\"", with: "_")
            .replacingOccurrences(of: "\r", with: "_").replacingOccurrences(of: "\n", with: "_")
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"name\"\r\n\r\n")
        append("\(safeName)\r\n")
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"file\"; filename=\"\(safeName)\"\r\n")
        append("Content-Type: \(mimeType)\r\n\r\n")
        body.append(data)
        append("\r\n--\(boundary)--\r\n")
        return body
    }
}
