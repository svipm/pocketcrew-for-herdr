import Foundation
import XCTest
@testable import PocketCrew

final class HostCompanionFilesTests: XCTestCase {
    func testDirectoryListingDecodesFilesAndLegacyResponseWithoutFiles() throws {
        let withFiles = Data("""
        {
          "path": "/work",
          "rootPath": "/work",
          "parent": "/",
          "isGitRepo": true,
          "directories": [{"name": "Sources", "path": "/work/Sources", "isGitRepo": false}],
          "files": [{"name": "main.swift", "path": "/work/main.swift", "size": 73, "modifiedAt": "2026-12-18T01:02:03Z", "isBinary": false}]
        }
        """.utf8)

        let listing = try JSONDecoder().decode(HostDirectoryListing.self, from: withFiles)
        XCTAssertEqual(listing.path, "/work")
        XCTAssertEqual(listing.directories.map(\.name), ["Sources"])
        XCTAssertEqual(listing.files?.first?.name, "main.swift")
        XCTAssertEqual(listing.files?.first?.size, 73)
        XCTAssertEqual(listing.files?.first?.modifiedAt, "2026-12-18T01:02:03Z")
        XCTAssertEqual(listing.files?.first?.isBinary, false)

        let legacy = Data("""
        {"path":"/work","rootPath":"/work","parent":null,"isGitRepo":false,"directories":[]}
        """.utf8)
        XCTAssertNil(try JSONDecoder().decode(HostDirectoryListing.self, from: legacy).files)
    }

    func testTextPreviewDecodesTruncationAndBinaryResponses() throws {
        let textJSON = Data("""
        {"path":"/work/readme.md","name":"readme.md","size":400000,"truncated":true,"isBinary":false,"mimeType":"text/markdown; charset=utf-8","content":"# Preview"}
        """.utf8)
        let text = try JSONDecoder().decode(HostFileReadResponse.self, from: textJSON)
        XCTAssertTrue(text.truncated)
        XCTAssertFalse(text.isBinary)
        XCTAssertEqual(text.mimeType, "text/markdown; charset=utf-8")
        XCTAssertEqual(text.content, "# Preview")

        let binaryJSON = Data("""
        {"path":"/work/image.png","name":"image.png","size":18,"truncated":false,"isBinary":true,"mimeType":"image/png","content":null}
        """.utf8)
        let binary = try JSONDecoder().decode(HostFileReadResponse.self, from: binaryJSON)
        XCTAssertTrue(binary.isBinary)
        XCTAssertNil(binary.content)
    }

    func testFileEndpointURLsEncodePathAndContractQueryParameters() throws {
        let base = try XCTUnwrap(URL(string: "http://127.0.0.1:47821"))
        let list = try XCTUnwrap(HostCompanionFileURL.list(baseURL: base, path: "/work/My Project"))
        let read = try XCTUnwrap(HostCompanionFileURL.read(baseURL: base, path: "/work/My Project/a.swift"))
        let download = try XCTUnwrap(HostCompanionFileURL.download(baseURL: base, path: "/work/My Project/a.swift"))

        XCTAssertEqual(list.path, "/v1/fs/list")
        XCTAssertEqual(URLComponents(url: list, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "path" })?.value, "/work/My Project")
        XCTAssertEqual(URLComponents(url: list, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "includeFiles" })?.value, "1")
        XCTAssertEqual(read.path, "/v1/fs/read")
        XCTAssertEqual(URLComponents(url: read, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "maxBytes" })?.value, "262144")
        XCTAssertEqual(download.path, "/v1/fs/download")
        XCTAssertEqual(URLComponents(url: download, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "path" })?.value, "/work/My Project/a.swift")
    }

    func testUploadResponseDecodesAndUploadURLUsesHostContract() throws {
        let response = try JSONDecoder().decode(HostFileUploadResponse.self, from: Data("""
        {"path":"/work/new.txt","name":"new.txt","size":12,"modifiedAt":"2026-12-18T02:03:04.000Z","overwritten":true}
        """.utf8))
        XCTAssertEqual(response.path, "/work/new.txt")
        XCTAssertEqual(response.name, "new.txt")
        XCTAssertEqual(response.size, 12)
        XCTAssertEqual(response.modifiedAt, "2026-12-18T02:03:04.000Z")
        XCTAssertTrue(response.overwritten)

        let base = try XCTUnwrap(URL(string: "http://127.0.0.1:47821"))
        let url = try XCTUnwrap(HostCompanionFileURL.upload(baseURL: base, directory: "/work/My Project", name: "new file.txt", overwrite: true))
        let query = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(url.path, "/v1/fs/upload")
        XCTAssertEqual(query.first(where: { $0.name == "dir" })?.value, "/work/My Project")
        XCTAssertEqual(query.first(where: { $0.name == "name" })?.value, "new file.txt")
        XCTAssertEqual(query.first(where: { $0.name == "overwrite" })?.value, "1")
    }
}
