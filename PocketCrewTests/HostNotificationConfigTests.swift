import Foundation
import XCTest
@testable import PocketCrew

final class HostNotificationConfigTests: XCTestCase {
    func testConfigDecodesPublicRedactedPayload() throws {
        let data = Data("""
        {"enabled":true,"provider":"ntfy","endpointUrl":"https://ntfy.sh","topic":"pocketcrew","events":["completed","error"],"cooldownSeconds":45,"hasBearerToken":true}
        """.utf8)
        let config = try JSONDecoder().decode(HostNotificationConfig.self, from: data)
        XCTAssertTrue(config.enabled)
        XCTAssertEqual(config.provider, .ntfy)
        XCTAssertEqual(config.endpointUrl, "https://ntfy.sh")
        XCTAssertEqual(config.topic, "pocketcrew")
        XCTAssertEqual(config.events, ["completed", "error"])
        XCTAssertEqual(config.cooldownSeconds, 45)
        XCTAssertTrue(config.hasBearerToken)
    }

    func testConfigUpdateEncodesOptionalSecretAndClearFlag() throws {
        let update = HostNotificationConfigUpdate(
            enabled: true,
            provider: .webhook,
            endpointUrl: "https://example.test/hook",
            topic: "",
            bearerToken: "secret",
            clearBearerToken: false,
            events: ["needs_approval"],
            cooldownSeconds: 30
        )
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(update)) as? [String: Any])
        XCTAssertEqual(object["provider"] as? String, "webhook")
        XCTAssertEqual(object["bearerToken"] as? String, "secret")
        XCTAssertEqual(object["clearBearerToken"] as? Bool, false)
        XCTAssertEqual(object["cooldownSeconds"] as? Int, 30)
    }

    func testNotificationTestResponseDecodesStatusAndProvider() throws {
        let result = try JSONDecoder().decode(HostNotificationTestResponse.self, from: Data("""
        {"ok":false,"provider":"bark","statusCode":503,"message":"Notification endpoint returned HTTP 503"}
        """.utf8))
        XCTAssertFalse(result.ok)
        XCTAssertEqual(result.provider, .bark)
        XCTAssertEqual(result.statusCode, 503)
        XCTAssertEqual(result.message, "Notification endpoint returned HTTP 503")
    }
}
