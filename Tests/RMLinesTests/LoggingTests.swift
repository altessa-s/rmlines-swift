// Copyright 2026 ALTESSA SOLUTIONS INC.
// Use of this source code is governed by an MIT-style license that can be
// found in the LICENSE file.

import Foundation
import Synchronization
import Testing

@testable import RMLines

// The one seam this package has with its host. The parser says what it could
// not read; where that goes is the host's to decide, and until it decides,
// nowhere — a library that writes to a terminal nobody is watching is a
// library that has to be worked around.

/// Tests for the logging sink.
@Suite("The diagnostics sink", .serialized)
struct RMLinesLogTests {
    /// Collects the lines a sink receives.
    private final class Collected: Sendable {
        /// The lines received with their levels.
        let lines = Mutex<[(RMLinesLog.Level, String)]>([])
        /// Installs this collector as the sink.
        func install() {
            RMLinesLog.install { level, message in
                self.lines.withLock { $0.append((level, message)) }
            }
        }
        /// The received messages without their levels.
        var messages: [String] { lines.withLock { $0.map(\.1) } }
    }

    /// Installs a collecting sink, logs an error and a debug line, and expects both back with their levels.
    @Test("An installed sink receives the line with its level")
    func installedSinkReceivesLines() {
        let collected = Collected()
        collected.install()

        defer { RMLinesLog.silence() }

        RMLinesLog.error("page: a stroke was lost")
        RMLinesLog.debug("render: unknown paragraph style 10")
        let seen = collected.lines.withLock { $0 }
        #expect(seen.contains { $0.0 == .error && $0.1 == "page: a stroke was lost" })
        #expect(seen.contains { $0.0 == .debug && $0.1 == "render: unknown paragraph style 10" })
    }

    /// Silences the sink and logs a debug line through an autoclosure, expecting the closure never to run and nothing to be delivered.
    @Test("With no sink installed nothing is built and nothing is written")
    func silenceIsTheDefault() {
        let collected = Collected()
        collected.install()
        RMLinesLog.silence()
        // The message is behind an autoclosure: with no sink there is not even
        // an interpolation, which is what makes a debug line on the parsing
        // path free. `built` proves the closure was never entered.
        let built = Mutex(false)
        RMLinesLog.debug(
            {
                built.withLock { $0 = true }
                return "never"
            }())
        #expect(built.withLock { $0 } == false)
        #expect(collected.messages.isEmpty)
    }

    /// Parses a page with a 24-byte zero payload where a stroke should be and expects one skipped block and an "unreadable" message at the sink.
    ///
    /// This is the one place a parse and a sink are exercised together. The sink is process-wide, so the test lives in this serialized suite and not beside the recovery tests, where it would race tests that silence the sink.
    @Test("A lost stroke reaches the sink as an error")
    func aLostStrokeIsSaidOutLoud() throws {
        let collected = Collected()
        collected.install()

        defer { RMLinesLog.silence() }

        var bytes = [UInt8](RMParser.header.utf8)
        // A stroke block whose payload is not a stroke.
        let payload = [UInt8](repeating: 0, count: 24)
        bytes += withUnsafeBytes(of: UInt32(payload.count).littleEndian) { Array($0) }
        bytes += [0, 1, 1, 0x05] + payload

        let page = try RMParser.parsePage(Data(bytes))
        #expect(page.skippedBlocks == 1)
        #expect(collected.messages.contains { $0.contains("unreadable") })
    }

    /// Parses an image with three vertices instead of four and expects one skipped block and two error lines at the sink.
    ///
    /// The page bytes come from `ParseRecoveryTests`. Without the log line the loss would read as an erasure.
    @Test("A lost image reaches the sink as an error")
    func aLostImageIsSaidOutLoud() throws {
        let collected = Collected()
        collected.install()

        defer { RMLinesLog.silence() }

        let page = try RMParser.parsePage(try imagePageWithThreeCorners())
        #expect(page.skippedBlocks == 1)
        let seen = collected.lines.withLock { $0 }
        #expect(seen.contains { $0.0 == .error && $0.1.contains("1 other blocks") })
        #expect(seen.contains { $0.0 == .error && $0.1.contains("3 vertices, not 4") })
    }

    /// Parses a stroke page with a mistyped group item and expects one skipped block and a "not a group" error at the sink.
    @Test("A lost group item reaches the sink as an error")
    func aLostGroupItemIsSaidOutLoud() throws {
        let collected = Collected()
        collected.install()

        defer { RMLinesLog.silence() }

        let page = try RMParser.parsePage(try strokePageWithAMistypedGroupItem())
        #expect(page.skippedBlocks == 1)
        let seen = collected.lines.withLock { $0 }
        #expect(seen.contains { $0.0 == .error && $0.1.contains("not a group") })
    }

    /// Installs two collectors in turn, logs once and expects only the second to receive the message.
    @Test("A second install replaces the first")
    func theLatestSinkStands() {
        let first = Collected()
        let second = Collected()
        first.install()
        second.install()

        defer { RMLinesLog.silence() }

        RMLinesLog.error("page: an image without a name in the attachment map is lost")
        #expect(first.messages.isEmpty)
        #expect(second.messages.count == 1)
    }
}

/// Tests for releasing a replaced sink.
extension RMLinesLogTests {
    /// Holds a semaphore and, when released, runs logging work on another thread to show that a retired sink can be freed without deadlock.
    private final class ReleaseProbe: Sendable {
        /// Semaphore signalled by `deinit` once the logging work it started has finished.
        let observed: DispatchSemaphore

        /// Creates a probe that signals the semaphore on release.
        init(observed: DispatchSemaphore) {
            self.observed = observed
        }

        deinit {
            // A host can drain logging work when its last sink reference goes away.
            let finished = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                RMLinesLog.debug("draining")
                finished.signal()
            }

            if finished.wait(timeout: .now() + 2) == .success { observed.signal() }
        }
    }

    /// Replaces or silences a sink whose captured probe logs from `deinit` and expects the release to finish within two seconds.
    @Test(arguments: [false, true])
    func retiredSinkCanDrainLoggingWork(replace: Bool) {
        let observed = DispatchSemaphore(value: 0)
        RMLinesLog.install { [probe = ReleaseProbe(observed: observed)] _, _ in
            withExtendedLifetime(probe) {}
        }

        if replace { RMLinesLog.install { _, _ in } } else { RMLinesLog.silence() }
        #expect(observed.wait(timeout: .now() + 2) == .success)
        RMLinesLog.silence()
    }
}
