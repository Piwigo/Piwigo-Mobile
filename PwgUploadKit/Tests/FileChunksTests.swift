//
//  FileChunksTests.swift
//  PwgUploadKitTests
//
//  Created by Eddy Lelièvre-Berna on 28/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import Foundation
import Testing
@testable import PwgUploadKit

@Suite("Chunks of a file to upload")
struct FileChunksTests {
    
    @Test("Small files are sent in two chunks", arguments: [2, 3, 499_999, 500_000])
    func smallFile(fileSize: Int) {
        #expect(FileChunks(fileSize: fileSize, maxChunkSize: 500_000).count == 2)
    }
    
    @Test("Larger files are split according to the chunk size",
          arguments: [(500_001, 2), (1_000_000, 2), (1_000_001, 3), (13_133_307, 27)])
    func largeFile(fileSize: Int, count: Int) {
        #expect(FileChunks(fileSize: fileSize, maxChunkSize: 500_000).count == count)
        #expect(FileChunks(fileSize: fileSize, maxChunkSize: 500_000).size == 500_000)
    }
    
    @Test("No chunk for an empty file or an unknown chunk size")
    func noChunk() {
        #expect(FileChunks(fileSize: 0, maxChunkSize: 500_000).count == 0)
        #expect(FileChunks(fileSize: 100, maxChunkSize: 0).count == 0)
    }
    
    @Test("The chunks cover the whole file and none is empty",
          arguments: [1, 2, 3, 999, 1_000, 1_001, 1_999, 2_000, 2_001, 12_345])
    func coverage(fileSize: Int) {
        let chunks = FileChunks(fileSize: fileSize, maxChunkSize: 1_000)
        let sizes = (1...chunks.count).map { chunk in
            min(chunk * chunks.size, fileSize) - (chunk - 1) * chunks.size
        }
        #expect(sizes.reduce(0, +) == fileSize)
        #expect(sizes.allSatisfy({ (1...1_000).contains($0) }))
    }
}
