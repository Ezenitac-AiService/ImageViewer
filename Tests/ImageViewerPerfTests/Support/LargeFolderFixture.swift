import Foundation

/// Generates a 10,000-entry mixed folder in a temp directory for SC-006 benchmarks (`T003`).
/// Files are tiny but genuine (valid PNG / `ftyp` / ZIP headers); the folder is removed by `tearDown()`.
struct LargeFolderFixture {
    static let pngBytes: Data = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="
    )!

    let root: URL
    let folderCount: Int
    let archiveCount: Int
    let videoCount: Int
    let imageCount: Int

    var totalEntries: Int { folderCount + archiveCount + videoCount + imageCount }

    init(totalEntries: Int = 10_000) throws {
        let fm = FileManager.default
        root = fm.temporaryDirectory
            .appendingPathComponent("iv-017-large-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try fm.createDirectory(at: root, withIntermediateDirectories: true)

        folderCount = totalEntries / 100          // 1%
        archiveCount = totalEntries / 100         // 1%
        videoCount = totalEntries / 20            // 5%
        imageCount = totalEntries - folderCount - archiveCount - videoCount

        for i in 0..<folderCount {
            try fm.createDirectory(at: root.appendingPathComponent("folder \(i)"), withIntermediateDirectories: false)
        }
        // End-of-central-directory-only archive (valid header, zero entries).
        var eocd = Data([0x50, 0x4B, 0x05, 0x06])
        eocd.append(Data(repeating: 0, count: 18))
        for i in 0..<archiveCount {
            try eocd.write(to: root.appendingPathComponent("archive \(i).cbz"))
        }
        var mp4 = Data([0x00, 0x00, 0x00, 0x18])
        mp4.append(contentsOf: Array("ftypisom".utf8))
        mp4.append(contentsOf: [0x00, 0x00, 0x02, 0x00])
        mp4.append(contentsOf: Array("isomiso2".utf8))
        for i in 0..<videoCount {
            try mp4.write(to: root.appendingPathComponent("clip \(i).mp4"))
        }
        for i in 0..<imageCount {
            try Self.pngBytes.write(to: root.appendingPathComponent("image \(i).png"))
        }
    }

    func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }
}
