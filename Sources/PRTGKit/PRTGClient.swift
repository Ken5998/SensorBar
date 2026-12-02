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
    /// Sensor counts of probes, groups and devices, for everything below them.
    public static let countColumns = "totalsens,upsens,downsens,partialdownsens,downacksens,warnsens,pausedsens,unusualsens,undefinedsens"
    public static let probeColumns = "objid,name,status,message,priority,parentid,position,groupnum,devicenum," + countColumns
    public static let groupColumns = "objid,name,probe,status,message,priority,parentid,position,groupnum,devicenum," + countColumns
    public static let deviceColumns = "objid,name,host,group,probe,status,message,priority,parentid,position," + countColumns
    public static let logColumns = "objid,datetime,parent,type,name,status,message"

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

    /// `/api/table.json?content=sensors` filtered by status. An empty list of statuses returns every sensor.
    public func fetchSensors(
        statuses: [SensorStatus] = SensorStatus.problemStatuses,
        limit: Int = 5000,
        parentID: Int? = nil,
        extraQuery: [(String, String)] = []
    ) async throws -> [PRTGSensor] {
        var query: [(String, String)] = [
            ("content", "sensors"),
            ("columns", Self.sensorColumns),
            ("count", String(limit)),
        ]
        if let parentID {
            query.append(("id", String(parentID)))
        }
        for status in statuses {
            query.append(("filter_status", String(status.rawValue)))
        }
        query += extraQuery
        let data = try await get("/api/table.json", query: query)
        return try PRTGParser.sensors(from: data)
    }

    /// `/api/table.json?content=probes|groups|devices`. `parentID` limits the result to
    /// that object and everything below it. PRTG's root group (id 0) is left out, and
    /// groups directly under it are returned as probes.
    public func fetchObjects(_ kind: PRTGObjectKind, parentID: Int? = nil, limit: Int = 50000, extraQuery: [(String, String)] = []) async throws -> [PRTGObject] {
        var query: [(String, String)]
        switch kind {
        case .probe:
            // Only probes sit directly under the root group.
            query = [("content", "probes"), ("columns", Self.probeColumns), ("filter_parentid", "0")]
        case .group:
            query = [("content", "groups"), ("columns", Self.groupColumns)]
        case .device:
            query = [("content", "devices"), ("columns", Self.deviceColumns)]
        case .sensor:
            return try await fetchSensors(statuses: [], limit: limit, parentID: parentID).map {
                PRTGObject(id: $0.id, kind: .sensor, name: $0.name, status: $0.status, message: $0.message, parentID: $0.parentID)
            }
        }
        query.append(("count", String(limit)))
        if let parentID {
            query.append(("id", String(parentID)))
        }
        query += extraQuery
        let data = try await get("/api/table.json", query: query)
        return try PRTGParser.objects(from: data, kind: kind).compactMap { object in
            guard object.id != PRTGTree.rootID else { return nil }
            var object = object
            if kind == .probe || (kind == .group && object.parentID == PRTGTree.rootID) {
                object.kind = .probe
            }
            return object
        }
    }

    /// The groups and devices directly below a probe or group, in tree order. With
    /// `parentID` 0 (PRTG's root group) these are the probes. Only this level is loaded,
    /// so it stays fast on servers with many thousands of sensors.
    public func fetchChildren(of parentID: Int) async throws -> [PRTGObject] {
        if parentID <= PRTGTree.rootID {
            var probes = try await fetchObjects(.probe)
            if probes.isEmpty {
                probes = try await fetchObjects(.group, extraQuery: [("filter_parentid", "0")])
            }
            return PRTGObject.treeOrder(probes.filter { $0.parentID == nil || $0.parentID == PRTGTree.rootID })
        }
        let level = [("filter_parentid", String(parentID))]
        async let groupsRequest = fetchObjects(.group, parentID: parentID, extraQuery: level)
        async let devicesRequest = fetchObjects(.device, parentID: parentID, extraQuery: level)
        let groups = try await groupsRequest
        let devices = try await devicesRequest
        // Keep only direct children, also if the server ignores the parent filter.
        let children = (groups + devices).filter { $0.id != parentID && ($0.parentID == nil || $0.parentID == parentID) }
        return PRTGObject.treeOrder(children)
    }

    /// Looks up one object by id, trying the given tables in order. A sensor is returned
    /// with kind `.sensor` and its device as parent.
    public func fetchObject(id: Int, kinds: [PRTGObjectKind] = [.device, .group, .sensor]) async throws -> PRTGObject? {
        let filter = [("filter_objid", String(id))]
        for kind in kinds {
            if kind == .sensor {
                if let sensor = try await fetchSensors(statuses: [], limit: 1, extraQuery: filter).first(where: { $0.id == id }) {
                    return PRTGObject(
                        id: sensor.id,
                        kind: .sensor,
                        name: sensor.name,
                        status: sensor.status,
                        message: sensor.message,
                        parentID: sensor.parentID
                    )
                }
            } else if let object = try await fetchObjects(kind == .probe ? .group : kind, limit: 1, extraQuery: filter).first(where: { $0.id == id }) {
                return object
            }
        }
        return nil
    }

    /// Searches probes, groups and devices by name, devices by address, and sensors by
    /// name (returning their devices). The search runs on the server, so it does not
    /// need the whole tree.
    public func search(_ text: String, limit: Int = 100) async throws -> [PRTGSearchResult] {
        let cleaned = text
            .replacingOccurrences(of: "(", with: " ")
            .replacingOccurrences(of: ")", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return [] }
        let filter = "@sub(\(cleaned))"
        async let groupsRequest = fetchObjects(.group, limit: limit, extraQuery: [("filter_name", filter)])
        async let devicesRequest = fetchObjects(.device, limit: limit, extraQuery: [("filter_name", filter)])
        async let hostsRequest = try? fetchObjects(.device, limit: limit, extraQuery: [("filter_host", filter)])
        async let sensorsRequest = try? fetchSensors(statuses: [], limit: limit, extraQuery: [("filter_name", filter)])

        var devices: [Int: PRTGSearchResult] = [:]
        for device in try await devicesRequest + (await hostsRequest ?? []) {
            devices[device.id] = PRTGSearchResult(object: device)
        }
        for sensor in await sensorsRequest ?? [] {
            guard let deviceID = sensor.parentID else { continue }
            var result = devices[deviceID] ?? PRTGSearchResult(object: PRTGObject(
                id: deviceID,
                kind: .device,
                name: sensor.device.isEmpty ? "Device \(deviceID)" : sensor.device,
                parentID: nil,
                groupName: sensor.group,
                probeName: sensor.probe
            ))
            result.matchingSensors.append(sensor.name)
            devices[deviceID] = result
        }
        let containers = try await groupsRequest.map { PRTGSearchResult(object: $0) }
        let byName: (PRTGSearchResult, PRTGSearchResult) -> Bool = {
            $0.object.name.localizedStandardCompare($1.object.name) == .orderedAscending
        }
        // Devices first: they are what people look for most.
        return devices.values.sorted(by: byName) + containers.sorted(by: byName)
    }

    /// All probes and groups, for choosing where to add a device.
    public func fetchContainers() async throws -> PRTGTree {
        let groups = try await fetchObjects(.group)
        return PRTGTree(probes: [], groups: groups, devices: [], sensors: [])
    }

    /// `/api/table.json?content=messages`: the log, newest first, optionally for one object and its children.
    public func fetchLog(objectID: Int? = nil, range: PRTGLogRange? = nil, limit: Int = 500) async throws -> [PRTGLogEntry] {
        var query: [(String, String)] = [
            ("content", "messages"),
            ("columns", Self.logColumns),
            ("count", String(limit)),
        ]
        if let objectID {
            query.append(("id", String(objectID)))
        }
        if let range {
            query.append(("filter_drel", range.rawValue))
        }
        let data = try await get("/api/table.json", query: query)
        return try PRTGParser.logEntries(from: data)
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

    /// Runs auto-discovery on a device or group, optionally with a device template
    /// file name such as `Linux SNMP.odt`.
    public func runAutoDiscovery(objectID: Int, template: String? = nil) async throws {
        var query: [(String, String)] = [("id", String(objectID))]
        if let template = template?.trimmingCharacters(in: .whitespacesAndNewlines), !template.isEmpty {
            query.append(("template", "\"" + template + "\""))
        }
        _ = try await get("/api/discovernow.htm", query: query)
    }

    /// Clones a device into a group or probe with a new name and address
    /// (`/api/duplicateobject.htm`). PRTG adds clones paused. Returns the new device id
    /// when it can be found.
    public func cloneDevice(sourceID: Int, name: String, host: String, targetGroupID: Int) async throws -> Int? {
        let (_, response) = try await send(
            "/api/duplicateobject.htm",
            query: [
                ("id", String(sourceID)),
                ("name", name),
                ("host", host),
                ("targetid", String(targetGroupID)),
            ],
            followRedirects: false
        )
        if let location = response.value(forHTTPHeaderField: "Location") {
            if let id = PRTGParser.objectID(fromRedirect: location), id != sourceID {
                return id
            }
        }
        // Some versions do not redirect: look the clone up by name in the target group.
        for attempt in 0..<5 {
            if attempt > 0 {
                try await Task.sleep(nanoseconds: 1_000_000_000)
            }
            let candidates = try await fetchObjects(.device, parentID: targetGroupID, limit: 500, extraQuery: [("filter_name", name)])
            let matches = candidates.filter { $0.id != sourceID && $0.name == name && ($0.host.isEmpty || $0.host == host) }
            if let newest = matches.max(by: { $0.id < $1.id }) {
                return newest.id
            }
        }
        return nil
    }

    // MARK: - Helpers

    /// Link to an object in the PRTG web interface (no credentials in the URL).
    public func webURL(forObjectID id: Int, kind: PRTGObjectKind = .sensor) -> URL? {
        PRTGRequestBuilder.webURL(base: connection.baseURL, objectID: id, kind: kind)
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
        try await send(path, query: query, includeAuth: includeAuth).data
    }

    /// Sends a GET request. With `followRedirects` false the redirect response itself is
    /// returned, so its `Location` header can be read.
    func send(
        _ path: String,
        query: [(String, String)],
        includeAuth: Bool = true,
        followRedirects: Bool = true
    ) async throws -> (data: Data, response: HTTPURLResponse) {
        guard let request = builder.request(path: path, query: query, includeAuth: includeAuth) else {
            throw PRTGError.invalidURL
        }

        let result: (Data, URLResponse)
        do {
            result = try await load(request, followRedirects: followRedirects)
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
            if followRedirects {
                let finalPath = http.url?.path.lowercased() ?? ""
                if finalPath != path.lowercased(), finalPath.contains("login") {
                    throw PRTGError.unauthorized(nil)
                }
            } else if let location = http.value(forHTTPHeaderField: "Location")?.lowercased(),
                      location.contains("login"), !location.contains("loginurl") {
                throw PRTGError.unauthorized(nil)
            }
            return (data, http)
        case 401, 403:
            throw PRTGError.unauthorized(PRTGParser.errorMessage(from: data))
        default:
            throw PRTGError.http(status: http.statusCode, message: PRTGParser.errorMessage(from: data))
        }
    }

    private func load(_ request: URLRequest, followRedirects: Bool) async throws -> (Data, URLResponse) {
        if followRedirects {
            return try await session.data(for: request)
        }
        let box = TaskBox()
        let session = self.session
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(Data, URLResponse), Error>) in
                let task = session.dataTask(with: request) { data, response, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if let response {
                        continuation.resume(returning: (data ?? Data(), response))
                    } else {
                        continuation.resume(throwing: URLError(.badServerResponse))
                    }
                }
                task.taskDescription = TrustDelegate.noRedirectTag
                box.task = task
                task.resume()
            }
        } onCancel: {
            box.task?.cancel()
        }
    }
}

private final class TaskBox: @unchecked Sendable {
    var task: URLSessionDataTask?
}

/// Accepts self-signed certificates for servers where the user allowed it, and stops
/// redirects for tasks tagged with `noRedirectTag`.
final class TrustDelegate: NSObject, URLSessionTaskDelegate {
    static let noRedirectTag = "sensorbar.no-redirect"

    let allowsUntrustedCertificates: Bool

    init(allowsUntrustedCertificates: Bool) {
        self.allowsUntrustedCertificates = allowsUntrustedCertificates
        super.init()
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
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

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(task.taskDescription == Self.noRedirectTag ? nil : request)
    }
}
