import Foundation
import GitUpKit
import Testing

@MainActor
@Suite("History layout benchmarks", .serialized)
struct GraphLayoutBenchmarks {
    @Test("Route queries across a long history", arguments: [2_000, 8_000])
    func connectorQueries(segmentCount: Int) {
        let obstacles = GICompactConnectorObstacles()
        let branch = NSObject()
        let connector = NSObject()
        for row in 0..<segmentCount {
            obstacles.append(start: CGPoint(x: 2, y: row), end: CGPoint(x: 2, y: row + 1), owner: branch)
        }
        var crossings: UInt = 0
        let time = ContinuousClock().measure {
            for row in stride(from: 0, to: segmentCount, by: 8) {
                let route = GICompactConnectorRoute(source: CGPoint(x: 0, y: Double(row) + 0.25),
                                                    destination: CGPoint(x: 4, y: Double(row) + 4.25), lane: 4)
                crossings += obstacles.crossings(route: route, excluding: connector)
            }
        }
        #expect(crossings == UInt(segmentCount / 8))
        print("connector queries, segments=\(segmentCount), elapsed=\(time)")
    }

    @Test("Build compact history with tip promotion and stale branches hidden",
          .enabled(if: ProcessInfo.processInfo.environment["GITUP_BENCHMARK_REPOSITORY"] != nil))
    func promotedHistory() throws {
        let path = try #require(ProcessInfo.processInfo.environment["GITUP_BENCHMARK_REPOSITORY"])
        let repository = try GCRepository(existingLocalRepository: path)
        let history = try repository.loadHistory(using: .none)
        let start = ContinuousClock.now
        let graph = try #require(GIGraph(history: history, options: GIGraphOptions(rawValue: 246), compactTipLimit: 5))
        print("promoted compact history, commits=\(history.allCommits.count), drawing nodes=\(graph.nodes.count), elapsed=\(start.duration(to: .now))")
    }

    // Pass TEST_RUNNER_GITUP_BENCHMARK_REPOSITORY=/absolute/path with xcodebuild.
    @Test("Build both layouts for a local archive",
          .enabled(if: ProcessInfo.processInfo.environment["GITUP_BENCHMARK_REPOSITORY"] != nil))
    func archiveLayout() throws {
        let path = try #require(ProcessInfo.processInfo.environment["GITUP_BENCHMARK_REPOSITORY"])
        let repository = try GCRepository(existingLocalRepository: path)
        let history = try repository.loadHistory(using: .none)
        for compact in [false, true] {
            try autoreleasepool {
                let start = ContinuousClock.now
                let graph = try #require(GIGraph(history: history, options: GIGraphOptions(rawValue: compact ? 33 : 1)))
                let elapsed = start.duration(to: .now)
                let view = GIGraphView(frame: .zero)
                let attachment = ContinuousClock().measure { view.graph = graph }
                print("view attachment, compact=\(compact), elapsed=\(attachment)")
                print("compact=\(compact), commits=\(history.allCommits.count), layers=\(graph.layers.count), elapsed=\(elapsed)")
            }
        }
    }
}
