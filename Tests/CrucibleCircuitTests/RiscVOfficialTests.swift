import Foundation
import Testing

@testable import CrucibleCircuit

/// The official riscv-tests of RV32I (rv32ui, github.com/riscv-software-src/riscv-tests), built by `scripts/riscv-tests` into raw
/// images from address 0 under Crucible's own environment (Validation/riscv): each test ends with ecall, gp 1 when it passed.
@Suite struct RiscVOfficialTests {
    /// Where the built tests lie: vendor/riscv/build in the repository.
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("vendor/riscv/build")

    static var images: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "bin" }.sorted { $0.path < $1.path }
    }

    /// The words of an image, its last word filled out with noughts.
    private func words(_ image: URL) throws -> [UInt32] {
        let bytes = [UInt8](try Data(contentsOf: image)) + [0, 0, 0]
        return stride(from: 0, to: bytes.count - 3, by: 4).map { start in
            (0..<4).reduce(UInt32(0)) { word, byte in word | UInt32(bytes[start + byte]) << UInt32(8 * byte) }
        }
    }

    @Test(.enabled(if: !RiscVOfficialTests.images.isEmpty, "the official tests are not built: run scripts/riscv-tests"))
    func everyOfficialTestOfTheBaseSetPasses() throws {
        // All 42 of rv32ui pass on the reference machine: each stops at its ecall with gp 1.
        let images = Self.images
        #expect(images.count == 42, "\(images.map(\.lastPathComponent))")
        for image in images {
            var machine = RV32I()
            try machine.load(try words(image))
            let stop = try machine.run(limit: 100_000)
            #expect(stop == .call && machine.registers[3] == 1, "\(image.lastPathComponent): stopped \(stop), gp \(machine.registers[3]), case \(machine.registers[3] >> 1) failed")
        }
    }

    @Test(.enabled(if: !RiscVOfficialTests.images.isEmpty, "the official tests are not built: run scripts/riscv-tests"))
    func thePipelineEndsEveryOfficialTestAsTheReferenceDoes() throws {
        // On the pipeline, guessing either way, with caches and without: the same stop, registers, memory and instructions done.
        var setups: [RVPipeline.Setup] = []
        for predictor in [RVPipeline.Predictor.notTaken, .twoBit] {
            for cached in [false, true] {
                var setup = RVPipeline.Setup()
                setup.predictor = predictor
                if cached { (setup.instructionCache, setup.dataCache) = (.init(blockBytes: 16, sets: 8, ways: 2), .init(blockBytes: 8, sets: 4, ways: 1)) }
                setups.append(setup)
            }
        }
        for image in Self.images {
            let program = try words(image)
            var reference = RV32I()
            try reference.load(program)
            let wanted = try reference.run(limit: 100_000)
            for setup in setups {
                var pipeline = RVPipeline(setup)
                try pipeline.load(program)
                let found = try pipeline.run(limit: 10_000_000)
                let same = found == wanted && pipeline.registers == reference.registers && pipeline.memory == reference.memory
                #expect(same && pipeline.counter == reference.counter && pipeline.counts.instructions == reference.executed, "\(image.lastPathComponent) with \(setup.predictor)")
            }
        }
    }
}
