//
//  UpdateCheckerTests.swift
//  ThermoControl
//
//  Version comparison and stubbed release requests. No test contacts GitHub.
//

import Foundation
import Testing
@testable import ThermoControlCore

struct UpdateCheckerTests {
    private let url = "https://example.com/r"

    @Test("a newer tag is an available update")
    func newer() {
        let u = UpdateChecker.evaluate(current: "0.2.0", tagName: "v0.2.1", url: url)
        #expect(u == AvailableUpdate(version: "0.2.1", url: url))
    }

    @Test("the leading v is stripped from the reported version")
    func stripsV() {
        let u = UpdateChecker.evaluate(current: "0.2.0", tagName: "v0.3.0", url: url)
        #expect(u?.version == "0.3.0")
        // A tag without a v works identically.
        #expect(UpdateChecker.evaluate(current: "0.2.0", tagName: "0.3.0", url: url)?.version == "0.3.0")
    }

    @Test("equal version is not an update")
    func equal() {
        #expect(UpdateChecker.evaluate(current: "0.2.1", tagName: "v0.2.1", url: url) == nil)
    }

    @Test("an older tag is not an update")
    func older() {
        #expect(UpdateChecker.evaluate(current: "0.2.1", tagName: "v0.2.0", url: url) == nil)
    }

    @Test("compare is numeric, not lexical (0.2.10 > 0.2.9)")
    func numeric() {
        #expect(UpdateChecker.evaluate(current: "0.2.9", tagName: "v0.2.10", url: url)?.version == "0.2.10")
        #expect(UpdateChecker.evaluate(current: "0.2.10", tagName: "v0.2.9", url: url) == nil)
    }

    @Test("a malformed or empty tag never yields a false update")
    func malformed() {
        // "vX.Y" → "X.Y" → parses to 0.0, which is never newer than a real version.
        #expect(UpdateChecker.evaluate(current: "0.2.0", tagName: "vX.Y", url: url) == nil)
        #expect(UpdateChecker.evaluate(current: "0.2.0", tagName: "", url: url) == nil)
        #expect(UpdateChecker.evaluate(current: "0.2.0", tagName: "v", url: url) == nil)
    }

    @Test("The check fetches the fork's latest release and falls back to its releases page")
    func fetchesForkRelease() async {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ReleaseResponse.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let result = await UpdateChecker.check(current: "0.2.0", session: session)
        #expect(result == .update(AvailableUpdate(
            version: "0.2.1", url: "https://github.com/andrej2704/ThermoControl/releases/latest")))
    }

    @Test("Disabling a scheduled update check before it starts never starts a request")
    func cancelledCheck() async {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [UnexpectedRequest.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let result = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await UpdateChecker.check(session: session)
        }.value
        #expect(result == .failed)
    }

    private final class UnexpectedRequest: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            Issue.record("A cancelled update check started a network request")
            client?.urlProtocol(self, didFailWithError: URLError(.cancelled))
        }
        override func stopLoading() {}
    }

    private final class ReleaseResponse: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            #expect(request.url?.absoluteString == "https://api.github.com/repos/andrej2704/ThermoControl/releases/latest")
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(#"{"tag_name":"v0.2.1"}"#.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }
}
