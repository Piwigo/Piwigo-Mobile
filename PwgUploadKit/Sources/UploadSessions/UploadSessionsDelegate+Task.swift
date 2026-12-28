//
//  UploadSessionsDelegate+Task.swift
//  PwgUploadKit
//
//  Created by Eddy Lelièvre-Berna on 24/12/2025.
//  Copyright © 2025 Piwigo.org. All rights reserved.
//

import Foundation
import PwgKit
import PwgAPIKit

// MARK: - Session Task Delegate
extension UploadSessionsDelegate: URLSessionTaskDelegate {
    
    public func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        
        // Get upload info from the task
        /// The challenge is answered whatever the headers: only the log needs the upload ID.
        let objectURIstr = task.originalRequest?.value(forHTTPHeaderField: pwgHTTPuploadID) ?? "?"
        let objectIDstr = URL(string: objectURIstr)?.lastPathComponent ?? objectURIstr
        UploadSessionsDelegate.logger.notice("\(objectIDstr) • Task-level authentication requested by server.")
        
        // Check authentication method
        let authMethod = challenge.protectionSpace.authenticationMethod
        guard [NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest].contains(authMethod)
        else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        
        // Get HTTP basic authentification credentials
        let account = ServerVars.shared.httpUsername
        let password = KeychainUtilities.password(forService: ServerVars.shared.service, account: account)
        if password.isEmpty {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        let credential = URLCredential(user: account,
                                       password: password,
                                       persistence: .forSession)
        completionHandler(.useCredential, credential)
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {

        // Get upload info from the task
        guard let objectURIstr = task.originalRequest?.value(forHTTPHeaderField: pwgHTTPuploadID),
              let identifier = task.originalRequest?.value(forHTTPHeaderField: pwgHTTPimageID)
        else {
            UploadSessionsDelegate.logger.error("Task \(task.taskIdentifier) did send \(bytesSent) bytes without upload HTTP header fields: ignored.")
            return
        }
        let objectIDstr = URL(string: objectURIstr)?.lastPathComponent ?? objectURIstr

        // Update counter
        Task { @UploadManagerActor in
            // Update UploadQueue cell and button shown in root album (or default album)
            let progress = UploadManager.shared.addBytes(bytesSent, toCounterWithID: objectIDstr)
            
            // Update progress bar
            DispatchQueue.main.async {
                let uploadInfo: [String : Any] = ["fileKey" : identifier,
                                                  "progressFraction" : progress]
                NotificationCenter.default.post(name: .pwgUploadProgress, object: nil, userInfo: uploadInfo)
            }
            
            // Log upload
            let bytes = UploadSessionsDelegate.bytesFormatter.string(from: NSNumber(value: bytesSent)) ?? ""
            let progressPercent = UploadSessionsDelegate.bytesFormatter.string(from: NSNumber(value: progress * 100)) ?? ""
            UploadSessionsDelegate.logger.notice("\(objectIDstr) • Task \(task.taskIdentifier) did send \(bytes) bytes | counter: \(progressPercent) %")
        }
    }
    
    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        
        // Get upload info from the task
        guard let objectURIstr = task.originalRequest?.value(forHTTPHeaderField: pwgHTTPuploadID),
              let chunkStr = task.originalRequest?.value(forHTTPHeaderField: pwgHTTPchunk), let chunk = Int(chunkStr),
              let chunksStr = task.originalRequest?.value(forHTTPHeaderField: pwgHTTPchunks), let chunks = Int(chunksStr),
              let taskDescription = task.taskDescription
        else {
            /// Not an upload task of ours (or its request is gone): nothing to update, and
            /// trapping here would kill the app while it runs in the background.
            UploadSessionsDelegate.logger.error("Task \(task.taskIdentifier) completed without upload HTTP header fields: ignored.")
            return
        }
        let objectIDstr = URL(string: objectURIstr)?.lastPathComponent ?? objectURIstr

        // The below code updates the stored cookie with the pwg_id returned by the server.
        // This allows to check that the upload session was well closed by the server.
        // For example by requesting image properties or an image deletion.
//        debugPrint("\(task.response.debugDescription)")
//        if let requestURL = task.originalRequest?.url,
//           let cookies = HTTPCookieStorage.shared.cookies(for: requestURL), cookies.count > 0,
//           var properties = cookies[0].properties {
//            let oldPwgID = cookies[0].value
//            debugPrint("oldPwgID => \(oldPwgID)")
//
//            if let response = task.response as? HTTPURLResponse,
//               let setCookie = response.allHeaderFields["Set-Cookie"] as? String {
//                let strPart2 = setCookie.components(separatedBy: "pwg_id=")
//                if strPart2.count > 1 {
//                    let newPwgID = strPart2[1].components(separatedBy: " ")[0].drop(while: {$0 == ";"})
//                    properties.updateValue(newPwgID, forKey: .value)
//                    if let cookie = HTTPCookie(properties: properties) {
//                        debugPrint("newPwgID => \(newPwgID)")
//                        HTTPCookieStorage.shared.setCookie(cookie)
//                    }
//                }
//            }
//        }

        // Manage the error type
        var pwgError: PwgKitError?
        if let error = error as? URLError {
            pwgError = .requestFailed(innerError: error)
        }
        else if let error = error as? DecodingError {
            pwgError = .decodingFailed(innerError: error)
        }
        else if let response = task.response as? HTTPURLResponse,
                  (200...299).contains(response.statusCode) == false {
            pwgError = .invalidStatusCode(statusCode: response.statusCode)
        }
        else if let error = error {
            pwgError = .otherError(innerError: error)
        }
        
        // Log task completion
        if let pwgError, taskDescription.contains(pwgHTTPCancelled) == false,
           taskDescription.contains(pwgHTTPRestarted) == false {
            UploadSessionsDelegate.logger.notice("\(objectIDstr) • Task \(task.taskIdentifier) of chunk \(chunk)/\(chunks) failed with error \(String(describing: pwgError.localizedDescription)).")
        } else {
            UploadSessionsDelegate.logger.notice("\(objectIDstr) • Task \(task.taskIdentifier) of chunk \(chunk)/\(chunks) completed.")
        }
        
        // Handle the response with the Upload Manager
        let sessionIdentifier = (task.taskDescription ?? "").components(separatedBy: " ").first
        switch sessionIdentifier {
        case pwgUploadBckgSessionID:
            Task { @UploadManagerActor in
                await UploadManager.shared.didCompleteBckgUploadTask(task, withError: pwgError)
            }
        default:
            UploadSessionsDelegate.logger.error("\(objectIDstr) • Task \(task.taskIdentifier) completed in unexpected session \(sessionIdentifier ?? "nil"): ignored.")
        }
    }
}
