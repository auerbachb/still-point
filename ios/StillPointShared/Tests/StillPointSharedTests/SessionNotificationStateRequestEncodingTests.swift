import Foundation
import Testing
@testable import StillPointShared

struct SessionNotificationStateRequestEncodingTests {
    @Test func countdownUsesTimeLeftAtSendAndDoesNotExtendAtEachRefresh() throws {
        let start = Date(timeIntervalSince1970: 1000)
        let finish = start.addingTimeInterval(300)
        func request(_ delay: Double, active: Bool = true, key: String? = "sit-a") -> SessionNotificationStateRequest {
            SessionNotificationStateRequest(
                active: active, sessionKey: key, expectedFinish: finish, now: start.addingTimeInterval(delay)
            )
        }
        let data = try JSONEncoder().encode(request(0))
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(body["remainingSeconds"] as? Int == 300)
        #expect(request(60.2).remainingSeconds == 240)
        #expect(request(299.5).remainingSeconds == 1)
        #expect(request(302).remainingSeconds == 1)
        #expect(request(60, active: false).remainingSeconds == nil)
        #expect(request(60, key: nil).remainingSeconds == nil)
        #expect(SessionNotificationStateRequest(active: true, sessionKey: "sit-a").remainingSeconds == nil)
    }

    @Test func testEncodesSessionKeyWhenSet() throws {
        let request = SessionNotificationStateRequest(active: true, sessionKey: "sit-a")

        let data = try JSONEncoder().encode(request)
        let jsonObject = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])

        #expect((jsonObject["active"] as? Bool) == true)
        #expect((jsonObject["sessionKey"] as? String) == "sit-a")
    }

    @Test func testOmitsSessionKeyWhenNil() throws {
        let request = SessionNotificationStateRequest(active: false)

        let data = try JSONEncoder().encode(request)
        let jsonObject = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])

        #expect((jsonObject["active"] as? Bool) == false)
        #expect(jsonObject["sessionKey"] == nil)
    }
}
