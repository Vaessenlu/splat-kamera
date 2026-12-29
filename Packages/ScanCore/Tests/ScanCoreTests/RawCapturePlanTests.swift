import Testing
@testable import ScanCore

@Suite struct RawCapturePlanTests {
    private enum Failure: Error { case noFile, stopped }

    @Test func prioritizesFullResolutionAndHonoursMeasuredChoice() {
        for preferred in RawFormat.allCases {
            #expect(RawCapturePlan(device: "iPhone16,2", preferred: preferred, verified: nil, only48: true).first == .pro48Balanced)
            #expect(RawCapturePlan(device: "iPhone16,2", preferred: preferred, verified: .pro48Speed, only48: true).first == .pro48Speed)
            #expect(RawCapturePlan(device: "Test", preferred: preferred, verified: .pro12Speed, only48: true).first.is48)
            #expect(RawCapturePlan(device: "Test", preferred: preferred, verified: nil, only48: false).first == preferred)
        }
    }

    @Test func retriesOnlyWhenThereIsNoFile() async throws {
        for first in [RawFormat.pro48Balanced, .pro48Speed] {
            var tried: [RawFormat] = []
            let (result, used) = try await RawCapturePlan.capture(first: first, retryIf: { _ in true }) { format in
                tried.append(format)
                if format == first { throw Failure.noFile }
                return 8064
            }
            #expect(result == 8064 && used != first && tried == [first, used])
            #expect(tried.filter { !$0.is48 }.isEmpty)
            tried.removeAll()
            let (small, _) = try await RawCapturePlan.capture(first: first, retryIf: { _ in true }) { format in
                tried.append(format)
                return 4032
            }
            #expect(small == 4032 && tried == [first])
        }
    }

    @Test func neverLoopsAndDoesNotRetryCancellationOrUnrelatedFailures() async {
        for (error, retry, count) in [(Failure.noFile as any Error, true, 2), (Failure.stopped, false, 1), (CancellationError(), true, 1)] {
            var attempts = 0
            do {
                _ = try await RawCapturePlan.capture(first: .pro48Speed, retryIf: { _ in retry }) { _ -> Int in
                    attempts += 1
                    throw error
                }
                Issue.record("Fehler verschluckt")
            } catch {}
            #expect(attempts == count)
        }
        #expect(RawCapturePlan.alternative(to: .bayer12) == nil)
        #expect(RawCapturePlan.alternative(to: .pro12Speed) == nil)
    }
}
