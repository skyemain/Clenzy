import SwiftUI
import Charts
import Darwin

struct HealthHistory: View {
    struct Sample: Identifiable {
        let time: Date
        let cpu: Double
        var id: Date { time }
    }
    @State private var samples: [Sample] = []
    @State private var busiest = ""
    let memory: MemorySnapshot
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("CPU · last two minutes", systemImage: "cpu").foregroundStyle(OpsTheme.mint)
            if let last = samples.last {
                Text("\(Int(last.cpu))% · " + busiest).font(.headline)
                Chart(samples) { sample in
                    LineMark(x: .value("Time", sample.time), y: .value("CPU", sample.cpu)).foregroundStyle(OpsTheme.mint)
                }.chartYScale(domain: 0...100).chartXAxis(.hidden).frame(height: 42)
            }
            if let wired = memory.wiredBytes, let compressed = memory.compressedBytes {
                let other = max(0, Int64(memory.usedBytes) - Int64(wired) - Int64(compressed))
                Text("Pressure: " + memory.pressure + " · Wired " + ByteFormat.string(from: Int64(wired)) + " · Compressed " + ByteFormat.string(from: Int64(compressed)) + " · Other used " + ByteFormat.string(from: other)).font(.caption)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).modifier(GlassCard())
        .task {
            while !Task.isCancelled {
                let result = await Task.detached(priority: .utility) {
                    let output = CommandResult.run("/usr/bin/top", ["-l","2","-s","1","-n","1","-o","cpu","-stats","pid,command,cpu"]).text
                    let lines = output.components(separatedBy: "\n")
                    let idle = lines.last(where: { $0.hasPrefix("CPU usage:") })?.components(separatedBy: ",").last?.split(separator: "%").first.flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                    let process = lines.last(where: { Int($0.split(separator: " ").first ?? "") != nil })?.split(separator: " ").dropFirst().dropLast().joined(separator: " ") ?? ""
                    return (idle, process)
                }.value
                guard !Task.isCancelled else { return }
                let now = Date()
                samples.removeAll { now.timeIntervalSince($0.time) > 120 }
                if let idle = result.0 { samples.append(Sample(time: now, cpu: 100 - idle)) }
                busiest = result.1
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
    }
}
