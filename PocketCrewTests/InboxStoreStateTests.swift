import XCTest
@testable import PocketCrew

final class InboxStoreStateTests: XCTestCase {
    func testConnectionStateIsLiveOnlyAfterConnectionCompletes() {
        XCTAssertFalse(ConnectionState.disconnected.isLive)
        XCTAssertFalse(ConnectionState.connecting(hostName: "工作电脑").isLive)
        XCTAssertFalse(ConnectionState.failed(hostName: "工作电脑", message: "超时").isLive)
        XCTAssertTrue(
            ConnectionState.connected(
                hostName: "工作电脑",
                serverName: "Herdr",
                serverVersion: "0.9.5"
            ).isLive
        )
    }

    func testGenerationGuardAcceptsCurrentResponseAndRejectsOldHostResponse() async {
        let result = await MainActor.run {
            (
                InboxStore.isCurrentGeneration(8, currentGeneration: 8),
                InboxStore.isCurrentGeneration(7, currentGeneration: 8)
            )
        }

        XCTAssertTrue(result.0)
        XCTAssertFalse(result.1)
    }

    func testRefreshFailureRemainsVisibleAndCanShowActionableNotice() async {
        let result = await MainActor.run { () -> (String?, String?, String?) in
            let store = InboxStore()
            store.reportRefreshFailure("连接超时", silent: true)
            let silentError = store.lastRefreshError
            let silentNotice = store.notice
            store.reportRefreshFailure("连接超时", silent: false)
            return (silentError, silentNotice, store.notice)
        }

        XCTAssertEqual(result.0, "连接超时")
        XCTAssertNil(result.1)
        XCTAssertEqual(result.2, "刷新会话列表失败：连接超时")
    }

    func testDisconnectClassificationOnlyRetriesTransientTransportErrors() async {
        let result = await MainActor.run {
            (
                InboxStore.isDisconnectError(URLError(.networkConnectionLost)),
                InboxStore.isDisconnectError(URLError(.badURL))
            )
        }

        XCTAssertTrue(result.0)
        XCTAssertFalse(result.1)
    }
}
