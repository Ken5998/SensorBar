import Foundation

/// A small client for the documented PRTG HTTP API (`/api/...`).
///
/// All requests are stateless GETs authenticated with query parameters, as described
/// in the PRTG manual ("HTTP API"). One client per server; call `invalidate()` when
/// the server configuration changes.
public final class PRTGClient: @unchecked Sendable {
    public let connection: PRTGConnection
    private let builder: PRTGRequestBuilder
    private let session: URLSession

    /// Columns requested for each sensor row.
    public static let sensorColumns = "objid,sensor,device,group,probe,status,message,lastvalue,priority,downtimesince,lastcheck,parentid"

    public init(connection: PRTGConnection, timeout: TimeInterval = 20) {
        self.connection = connection
        self.builder = PRTGRequestBuilder(connection: connection)

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout * 3
        configuration.waitsForConnectivity = false
        configuration.httpMaximumConnectionsPerHost = 4
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil

        let delegate = TrustDelegate(allowsUntrustedCertificates: connection.allowsUntrustedCertificates)
        self.session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    /// Cancels running requests and releases the session.
    public func invalidate() {
        session.invalidateAndCancel()
    }

    // MARK: - Reading

    /// `/api/getstatus.htm?id=0`: version, alarm counters and the user's permissions.
    public func fetchSystemStatus() async throws -> PRTGSystemStatus {
        let data = try await get("/api/getstatus.htm", query: [("id", "0")])
        return try PRTGParser.systemStatus(from: data)
    }

    /// `/api/table.json?content=sensors` filtered by status.
    public func fetchSensors(statuses: [SensorStatus] = SensorStatus.problemStatuses, limit: Int = 5000) async throws -> [PRTGSensor] {
        var query: [(String, String)] = [
            ("content", "sensors"),
            ("columns", Self.sensorColumns),
            ("count", String(limit)),
        ]
        for status in statuses {
            query.append(("filter_status", String(status.rawValue)))
        }
        let data = try await get("/api/table.json", query: query)
        return try PRTGParser.sensors(from: data)
    }

    // MARK: - Actions

    /// Acknowledges an alarm. Without a duration the acknowledgement lasts until the sensor changes state.
    public func acknowledgeAlarm(sensorID: Int, message: String, durationMinutes: Int? = nil) async throws {
        var query: [(String, String)] = [("id", String(sensorID)), ("ackmsg", message)]
        if let durationMinutes {
            query.append(("duration", String(durationMinutes)))
        }
        _ = try await get("/api/acknowledgealarm.htm", query: query)
    }

    /// Pauses an object, indefinitely or for a number of minutes.
    public func pause(objectID: Int, message: String, durationMinutes: Int? = nil) async throws {
        if let durationMinutes {
            _ = try await get("/api/pauseobjectfor.htm", query: [
                ("id", String(objectID)),
                ("pausemsg", message),
                ("duration", String(durationMinutes)),
            ])
        } else {
            _ = try await get("/api/pause.htm", query: [
                ("id", String(objectID)),
                ("pausemsg", message),
                ("action", "0"),
            ])
        }
    }

    /// Resumes a paused object.
    public func resume(objectID: Int) async throws {
        _ = try await get("/api/pause.htm", query: [("id", String(objectID)), ("action", "1")])
    }

    /// Triggers an immediate scan.
    public func scanNow(objectID: Int) async throws {
        _ = try await get("/api/scannow.htm", query: [("id", String(objectID))])
    }

    // MARK: - Helpers

    /// Link to an object in the PRTG web interface (no credentials in the URL).
    public func webURL(forObjectID id: Int) -> URL? {
        PRTGRequestBuilder.webURL(base: connection.baseURL, objectID: id)
    }

    /// Exchanges a username and password for the account's passhash, so the password never has to be stored.
    public static func fetchPasshash(baseURL: URL, username: String, password: String, allowsUntrustedCertificates: Bool) async throws -> String {
        let client = PRTGClient(connection: PRTGConnection(
            baseURL: baseURL,
            auth: .password(username: username, password: password),
            allowsUntrustedCertificates: allowsUntrustedCertificates
        ))
        defer { client.invalidate() }
        let data = try await client.get("/api/getpasshash.htm", query: [])
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            throw PRTGError.unauthorized(PRTGParser.errorMessage(from: data))
        }
        return text
    }

    func get(_ path: String, query: [(String, String)], includeAuth: Bool = true) async throws -> Data {
        guard let request = builder.request(path: path, query: query, includeAuth: includeAuth) else {
            throw PRTGError.invalidURL
        }

        let result: (Data, URLResponse)
        do {
            result = try await session.data(for: request)
        } catch let error as URLError {
            if error.code == .cancelled {
                throw CancellationError()
            }
            throw PRTGError(urlError: error)
        }

        let (data, response) = result
        guard let http = response as? HTTPURLResponse else {
            throw PRTGError.invalidResponse("not an HTTP response")
        }

        switch http.statusCode {
        case 200..<400:
            // Action endpoints redirect to the login page when the credentials are wrong.
            let finalPath = http.url?.path.lowercased() ?? ""
            if finalPath != path.lowercased(), finalPath.contains("login") {
                throw PRTGError.unauthorized(nil)
            }
            return data
        case 401, 403:
            throw PRTGError.unauthorized(PRTGParser.errorMessage(from: data))
        default:
            throw PRTGError.http(status: http.statusCode, message: PRTGParser.errorMessage(from: data))
        }
    }
}

/// Accepts self-signed certificates for servers where the user allowed it.
final class TrustDelegate: NSObject, URLSessionDelegate {
    let allowsUntrustedCertificates: Bool

    init(allowsUntrustedCertificates: Bool) {
        self.allowsUntrustedCertificates = allowsUntrustedCertificates
        super.init()
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        #if canImport(Security)
        if allowsUntrustedCertificates,
           challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }
        #endif
        completionHandler(.performDefaultHandling, nil)
    }
}
