/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

import Foundation
import Testing

@testable import SidecarClient

@Suite struct ControlChannelTests {
  static let client = ControlChannel.ClientInfo(name: "FreelensApp", version: "1.0.0")

  /// Opens a channel on a memory transport, answering `hello` with the ready fixture.
  private func openChannel() async throws -> (ControlChannel, MemoryTransport, SentFrames) {
    let transport = MemoryTransport()
    var sent = SentFrames(transport)
    async let channel = ControlChannel.open(transport: transport, client: Self.client)

    #expect(try await sent.next() == (try Fixtures.frame("hello.json")))
    try await transport.deliver(fixture: "ready.json")

    return (try await channel, transport, sent)
  }

  @Test func sendsTheHelloFixtureAndReadsReady() async throws {
    let (channel, _, _) = try await openChannel()

    #expect(
      channel.ready
        == .init(protocolVersion: 1, sidecarVersion: "2.0.0", capabilities: ["request", "message", "subscribe"]))
    #expect(await !channel.isClosed)
  }

  @Test func refusesAReadyOfAnotherVersion() async throws {
    let transport = MemoryTransport()
    await transport.deliver(#"{"v":1,"type":"ready","protocolVersion":2,"sidecarVersion":"3","capabilities":[]}"#)

    await #expect(throws: SidecarClientError.unsupportedVersion(2)) {
      try await ControlChannel.open(transport: transport, client: Self.client)
    }
    #expect(await transport.closeCode == CloseCode.normal)
  }

  @Test func reportsCloseCode4401AsAnUnsupportedVersion() async throws {
    let transport = MemoryTransport()
    await transport.close(code: CloseCode.unsupportedVersion)

    await #expect(throws: SidecarClientError.unsupportedVersion(sidecarProtocolVersion)) {
      try await ControlChannel.open(transport: transport, client: Self.client)
    }
  }

  @Test func refusesAFirstFrameThatIsNotReady() async throws {
    let transport = MemoryTransport()
    try await transport.deliver(fixture: "pong.json")

    await #expect(throws: SidecarClientError.handshakeFailed("The first frame of the sidecar is not ready")) {
      try await ControlChannel.open(transport: transport, client: Self.client)
    }
    #expect(await transport.closeCode == CloseCode.normal)
  }

  @Test func timesOutWithoutReady() async throws {
    let transport = MemoryTransport()

    await #expect(throws: SidecarClientError.timeout) {
      try await ControlChannel.open(transport: transport, client: Self.client, readyTimeout: .milliseconds(50))
    }
    #expect(await transport.closeCode == CloseCode.normal)
  }

  @Test func answersARequestWithThePayload() async throws {
    let (channel, transport, sent) = try await openChannel()
    var frames = sent
    let request = try Fixtures.frame("request.json")
    guard case .request(_, let channelName, let payload) = request else { return }

    async let answer = channel.request(channelName, payload: payload)

    #expect(try await frames.next() == request)
    try await transport.deliver(fixture: "response-ok.json")
    #expect(try await answer == .null)
  }

  @Test func throwsTheErrorOfAFailedResponse() async throws {
    let (channel, transport, sent) = try await openChannel()
    var frames = sent

    async let first = channel.request("first")
    _ = try await frames.next()
    let second = Task { try await channel.request("unknown") }
    #expect(try await frames.next() == .request(id: "r-2", channel: "unknown", payload: .null))

    // Responses come in any order.
    try await transport.deliver(fixture: "response-error.json")
    try await transport.deliver(fixture: "response-ok.json")

    await #expect(
      throws: ProtocolError(code: .channelNotFound, message: "No handler for channel", details: ["channel": "unknown"])
    ) { try await second.value }
    #expect(try await first == .null)
  }

  @Test func sendsTheMessageFixture() async throws {
    let (channel, _, sent) = try await openChannel()
    var frames = sent
    let message = try Fixtures.frame("message.json")
    guard case .message(let name, let payload) = message else { return }

    try await channel.send(message: name, payload: payload)
    #expect(try await frames.next() == message)
  }

  @Test func deliversTheEventsOfASubscription() async throws {
    let (channel, transport, sent) = try await openChannel()
    var frames = sent

    async let subscribing = channel.subscribe("catalog-entities")
    #expect(try await frames.next() == (try Fixtures.frame("subscribe.json")))
    try await transport.deliver(fixture: "subscribed.json")
    let subscription = try await subscribing

    try await transport.deliver(fixture: "event.json")
    var events = subscription.makeAsyncIterator()
    #expect(try await events.next() == [["metadata": ["uid": "abc"]]])
    #expect(subscription.id == "s-1")
  }

  @Test func throwsTheErrorWithIdThatAnswersASubscribe() async throws {
    let (channel, transport, sent) = try await openChannel()
    var frames = sent

    async let first = channel.subscribe("catalog-entities")
    _ = try await frames.next()
    try await transport.deliver(fixture: "subscribed.json")
    _ = try await first

    let second = Task { try await channel.subscribe("nope") }
    #expect(try await frames.next() == .subscribe(id: "s-2", channel: "nope"))
    try await transport.deliver(fixture: "error-subscribe.json")

    await #expect(
      throws: ProtocolError(code: .channelNotFound, message: "No handler for channel", details: ["channel": "nope"])
    ) { try await second.value }

    // The failed subscription does not take the channel down.
    async let request = channel.request("still-open")
    #expect(try await frames.next() == .request(id: "r-1", channel: "still-open", payload: .null))
    try await transport.deliver(fixture: "response-ok.json")
    #expect(try await request == .null)
  }

  @Test func sendsUnsubscribeWhenTheIterationEnds() async throws {
    let (channel, transport, sent) = try await openChannel()
    var frames = sent

    async let subscribing = channel.subscribe("catalog-entities")
    _ = try await frames.next()
    try await transport.deliver(fixture: "subscribed.json")
    let subscription = try await subscribing

    let reader = Task {
      for try await _ in subscription {}
    }
    reader.cancel()
    _ = await reader.result

    #expect(try await frames.next() == (try Fixtures.frame("unsubscribe.json")))
  }

  @Test func answersAPingWithThePongOfTheSameNonce() async throws {
    let (_, transport, sent) = try await openChannel()
    var frames = sent

    try await transport.deliver(fixture: "ping.json")
    #expect(try await frames.next() == (try Fixtures.frame("pong.json")))
  }

  @Test func pingsTheSidecar() async throws {
    let (channel, transport, sent) = try await openChannel()
    var frames = sent

    async let ping: Void = channel.ping()
    guard case .ping(let nonce) = try await frames.next() else {
      Issue.record("Expected a ping")
      return
    }
    await transport.deliver(Frame.pong(nonce: nonce).encoded())
    try await ping
  }

  @Test func timesOutAPingWithoutPong() async throws {
    let (channel, _, _) = try await openChannel()

    await #expect(throws: SidecarClientError.timeout) { try await channel.ping(timeout: .milliseconds(50)) }
    #expect(await !channel.isClosed)
  }

  @Test func keepsGoingAfterAnErrorWithoutIdAndInvalidFrames() async throws {
    let (channel, transport, sent) = try await openChannel()
    var frames = sent

    async let answer = channel.request("a")
    _ = try await frames.next()
    try await transport.deliver(fixture: "error.json")
    await transport.deliver("not json")
    await transport.deliver(#"{"v":1,"type":"response","id":"r-9","ok":true,"payload":1}"#)
    try await transport.deliver(fixture: "hello.json")
    try await transport.deliver(fixture: "response-ok.json")

    #expect(try await answer == .null)
  }

  @Test func failsEverythingOpenWhenTheSidecarCloses() async throws {
    let (channel, transport, sent) = try await openChannel()
    var frames = sent

    async let subscribing = channel.subscribe("catalog-entities")
    _ = try await frames.next()
    try await transport.deliver(fixture: "subscribed.json")
    let subscription = try await subscribing

    let answer = Task { try await channel.request("a") }
    _ = try await frames.next()

    await transport.close(code: CloseCode.replaced)

    await #expect(throws: SidecarClientError.closed(code: CloseCode.replaced)) { try await answer.value }
    await #expect(throws: SidecarClientError.closed(code: CloseCode.replaced)) {
      for try await _ in subscription {}
    }
    #expect(await channel.waitUntilClosed() == .closed(code: CloseCode.replaced))
    await #expect(throws: SidecarClientError.closed(code: CloseCode.replaced)) { try await channel.request("b") }
    await #expect(throws: SidecarClientError.closed(code: CloseCode.replaced)) {
      try await channel.send(message: "c")
    }
  }

  @Test func cancelsARequest() async throws {
    let (channel, transport, sent) = try await openChannel()
    var frames = sent

    let request = Task { try await channel.request("slow") }
    _ = try await frames.next()
    request.cancel()

    await #expect(throws: CancellationError.self) { try await request.value }

    // The late response is ignored.
    try await transport.deliver(fixture: "response-ok.json")
    async let next = channel.request("next")
    #expect(try await frames.next() == .request(id: "r-2", channel: "next", payload: .null))
    await transport.deliver(#"{"v":1,"type":"response","id":"r-2","ok":true,"payload":2}"#)
    #expect(try await next == 2)
  }

  @Test func closesWithCode1000() async throws {
    let (channel, transport, _) = try await openChannel()

    await channel.close()

    #expect(await transport.closeCode == CloseCode.normal)
    #expect(await channel.waitUntilClosed() == .closed(code: CloseCode.normal))
  }
}
