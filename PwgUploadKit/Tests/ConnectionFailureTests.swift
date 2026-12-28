//
//  ConnectionFailureTests.swift
//  PwgUploadKitTests
//
//  Created by Eddy Lelièvre-Berna on 28/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import Foundation
import Testing
import PwgKit

@Suite("Failures worth retrying because the connection failed")
struct ConnectionFailureTests {
    
    @Test("Lost connections are worth retrying",
          arguments: [URLError.Code.networkConnectionLost, .timedOut, .notConnectedToInternet,
                      .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed])
    func lostConnection(code: URLError.Code) {
        #expect(PwgKitError.requestFailed(innerError: URLError(code)).connectionFailed)
    }
    
    @Test("Other request failures are not",
          arguments: [URLError.Code.cancelled, .badURL, .unsupportedURL, .serverCertificateUntrusted])
    func otherRequestFailure(code: URLError.Code) {
        #expect(PwgKitError.requestFailed(innerError: URLError(code)).connectionFailed == false)
    }
    
    @Test("Refusals of the server are not")
    func refusal() {
        #expect(PwgKitError.invalidStatusCode(statusCode: 415).connectionFailed == false)
        #expect(PwgKitError.missingAsset.connectionFailed == false)
    }
}
