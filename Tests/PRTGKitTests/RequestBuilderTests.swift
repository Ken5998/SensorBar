import XCTest
@testable import PRTGKit

final class RequestBuilderTests: XCTestCase {
    func testNormalizesBaseURL() {
        XCTAssertEqual(PRTGConnection.normalizeBaseURL("prtg.example.com")?.absoluteString, "https://prtg.example.com")
        XCTAssertEqual(PRTGConnection.normalizeBaseURL(" http://10.0.0.5:8080/ ")?.absoluteString, "http://10.0.0.5:8080")
        XCTAssertEqual(PRTGConnection.normalizeBaseURL("HTTPS://prtg.example.com/index.htm")?.absoluteString, "https://prtg.example.com")
        XCTAssertEqual(PRTGConnection.normalizeBaseURL("https://host/prtg/welcome.htm?x=1#top")?.absoluteString, "https://host/prtg")
        XCTAssertNil(PRTGConnection.normalizeBaseURL(""))
        XCTAssertNil(PRTGConnection.normalizeBaseURL("   "))
        XCTAssertNil(PRTGConnection.normalizeBaseURL("ftp://host"))
    }

    func testPasshashAuthIsEncoded() {
        let connection = PRTGConnection(
            baseURL: URL(string: "https://prtg.example.com/sub")!,
            auth: .passhash(username: "dom\\ad min+1", passhash: "12345")
        )
        let url = PRTGRequestBuilder(connection: connection).url(
            path: "/api/table.json",
            query: [("content", "sensors"), ("filter_status", "5"), ("filter_status", "4")]
        )
        XCTAssertEqual(
            url?.absoluteString,
            "https://prtg.example.com/sub/api/table.json?content=sensors&filter_status=5&filter_status=4&username=dom%5Cad%20min%2B1&passhash=12345"
        )
    }

    func testAPITokenUsesApitokenParameter() {
        let connection = PRTGConnection(baseURL: URL(string: "https://prtg")!, auth: .apiToken("ABC=+/"))
        let url = PRTGRequestBuilder(connection: connection).url(path: "api/getstatus.htm", query: [("id", "0")])
        XCTAssertEqual(url?.absoluteString, "https://prtg/api/getstatus.htm?id=0&apitoken=ABC%3D%2B%2F")
    }

    func testMessagesAreEncoded() {
        XCTAssertEqual(
            PRTGRequestBuilder.encode([("ackmsg", "Ack & done ✓"), ("x", "a=b")]),
            "ackmsg=Ack%20%26%20done%20%E2%9C%93&x=a%3Db"
        )
    }

    func testRequestWithoutAuth() {
        let connection = PRTGConnection(baseURL: URL(string: "https://prtg")!, auth: .apiToken("secret"))
        let request = PRTGRequestBuilder(connection: connection).request(path: "/sensor.htm", query: [("id", "1")], includeAuth: false)
        XCTAssertEqual(request?.url?.absoluteString, "https://prtg/sensor.htm?id=1")
        XCTAssertEqual(request?.httpMethod, "GET")
    }

    func testWebURL() {
        let url = PRTGRequestBuilder.webURL(base: URL(string: "https://prtg.example.com/sub")!, objectID: 2058)
        XCTAssertEqual(url?.absoluteString, "https://prtg.example.com/sub/sensor.htm?id=2058")
    }
}
