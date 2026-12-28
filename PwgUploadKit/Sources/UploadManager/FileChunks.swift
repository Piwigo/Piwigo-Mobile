//
//  FileChunks.swift
//  PwgUploadKit
//
//  Created by Eddy Lelièvre-Berna on 28/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import Foundation

/// Describes how a file is split into chunks before being uploaded with pwg.images.uploadAsync.
///
/// A file is always sent in at least two chunks. The system may send a request of the background
/// session again after a loss of connection, although the server processed it. When the file is sent
/// in one piece, the server cannot tell and creates a second image. When it is sent in several chunks,
/// the server deleted the others while merging them: it only finds the last chunk and creates nothing.
struct FileChunks: Equatable {
    
    let count: Int
    let size: Int       // Size in bytes of all chunks but the last one, which may be smaller
    
    init(fileSize: Int, maxChunkSize: Int) {
        guard fileSize > 0, maxChunkSize > 0 else {
            count = 0
            size = 0
            return
        }
        if fileSize <= maxChunkSize {
            size = fileSize / 2 + fileSize % 2
        } else {
            size = maxChunkSize
        }
        count = fileSize / size + (fileSize % size == 0 ? 0 : 1)
    }
}
