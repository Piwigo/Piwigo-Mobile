//
//  JSONManager.swift
//  PwgAPIKit
//
//  Created by Eddy Lelièvre-Berna on 24/12/2025.
//  Copyright © 2025 Piwigo.org. All rights reserved.
//

import os
import Foundation
import PwgKit

public final class JSONManager: @unchecked Sendable {
    
    // Logs JSON activities
    /// sudo log collect --device --start '2023-04-07 15:00:00' --output piwigo.logarchive
    static let logger = PwgLogger(subsystem: "org.piwigo.apiKit", category: String(describing: JSONManager.self))

    // Singleton
    public static let shared = JSONManager()

    // Common functions for retrieving JSON data
    /// Piwigo returns its errors 4xx and 5xx with the corresponding HTTP status code. They are reported
    /// as .invalidStatusCode by default, i.e. without the message of Piwigo, and a 403 error requires a logout.
    /// Set readsErrorReply to true for the methods whose errors are expected: the reply is then decoded,
    /// so that the caller gets either .pwgError or an object when the error is a valid state.
    public nonisolated
    func postRequest<T: Decodable & Sendable>(withMethod method: String, paramDict: [String: Any],
                                              jsonObjectClientExpectsToReceive: T.Type,
                                              countOfBytesClientExpectsToReceive: Int64,
                                              allowsCostlyNetworkAccess: Bool = true,
                                              readsErrorReply: Bool = false) async throws(PwgKitError) -> T {

        // Create POST request
        let url = URL(string: ServerVars.shared.service + "/ws.php?format=json&method=\(method)")
        var request = URLRequest(url: url!)
        request.httpMethod = "POST"

        // Refuse cellular networks marked as expensive by iOS and Low Data Mode if requested
        /// The request then fails with URLError.notConnectedToInternet.
        request.allowsExpensiveNetworkAccess = allowsCostlyNetworkAccess
        request.allowsConstrainedNetworkAccess = allowsCostlyNetworkAccess
        request.addValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.addValue("application/json", forHTTPHeaderField: "Accept")
        request.addValue("utf-8", forHTTPHeaderField: "Accept-Charset")
        
        // Identify requests performed for a specific album
        // so that they can be easily cancelled.
        if [pwgCategoriesGetList, pwgCategoriesGetImages].contains(method),
           let albumId = paramDict["cat_id"] as? Int {
            request.setValue(String(albumId), forHTTPHeaderField: HTTPCatID)
        }
        
        // Set HTTP header when API keys are used
        request.setAPIKeyHTTPHeader(for: method)
        
        // Combine percent encoded parameters
        request.httpBody = httpBody(for: paramDict, ofMethod: method)
        
        // Do {} below is used to allow typed throws
        // withCheckedThrowingContinuation() requires any Error
        do {
            // Launch the HTTP(S) request
            return try await withCheckedThrowingContinuation { continuation in
                let task = dataSession.dataTask(with: request) { data, response, error in
                    
                    // Communication error?
                    if let error = error as? URLError {
                        continuation.resume(throwing: PwgKitError.requestFailed(innerError: error))
                        return
                    }
                    
                    // Valid response?
                    guard let jsonData = data, let httpResponse = response as? HTTPURLResponse
                    else {
                        continuation.resume(throwing: PwgKitError.invalidResponse)
                        return
                    }
                    
                    // Absence of HTTP error?
                    guard (200...299).contains(httpResponse.statusCode)
                    else {
                        let statusCode = httpResponse.statusCode
                        if readsErrorReply {
                            continuation.resume(with: JSONManager.result(ofErrorReply: jsonData, statusCode: statusCode,
                                                                         expecting: T.self))
                        } else {
                            continuation.resume(throwing: PwgKitError.invalidStatusCode(statusCode: statusCode))
                        }
                        return
                    }
                    
                    // Data received?
                    guard jsonData.isEmpty == false
                    else {
                        continuation.resume(throwing: PwgKitError.emptyJSONobject)
                        return
                    }
                    
                    // Try decoding JSON object
                    let decoder = JSONDecoder()
                    do {
                        let pwgData = try decoder.decode(T.self, from: jsonData)
                        
                        // Log returned data
                        let countsOfBytes = jsonData.count
#if DEBUG
                        let dataStr = String(decoding: jsonData.prefix(100), as: UTF8.self) + "…"
                        //                let dataStr = String(decoding: jsonData, as: UTF8.self)
                        JSONManager.logger.notice("\(method) returned \(countsOfBytes) bytes: \(dataStr)")
#else
                        JSONManager.logger.notice("\(method) returned \(countsOfBytes) bytes.")
#endif
                        
                        // Return decoded object
                        continuation.resume(returning: pwgData)
                    }
                    catch let DecodingError.dataCorrupted(context) {
                        // Piwigo error?
                        if let pwgError = context.underlyingError as? PwgKitError {
                            continuation.resume(throwing: pwgError)
                        }
                        else {
                            self.cleanAndRetryDecoding(jsonData, withDecoder: decoder, forMethod: method,
                                                       jsonObjectClientExpectsToReceive: T.self,
                                                       error: DecodingError.dataCorrupted(context)) { result in
                                switch result {
                                case .success(let decodedData):
                                    continuation.resume(returning: decodedData)
                                case .failure(let error):
                                    continuation.resume(throwing: error)
                                }
                            }
                        }
                    }
                    catch let error as DecodingError {
                        self.cleanAndRetryDecoding(jsonData, withDecoder: decoder, forMethod: method,
                                                   jsonObjectClientExpectsToReceive: T.self,
                                                   error: error) { result in
                            switch result {
                            case .success(let decodedData):
                                continuation.resume(returning: decodedData)
                            case .failure(let error):
                                continuation.resume(throwing: error)
                            }
                        }
                    }
                    catch let error {
                        continuation.resume(throwing: PwgKitError.otherError(innerError: error))
                    }
                }
                
                // Tell the system how many bytes are expected to be exchanged
                task.countOfBytesClientExpectsToSend = Int64((request.httpBody ?? Data()).count +
                                                             (request.allHTTPHeaderFields ?? [:]).count)
                task.countOfBytesClientExpectsToReceive = countOfBytesClientExpectsToReceive
                
                // Sets the task description from the method
                if let pos = method.lastIndex(of: "=") {
                    task.taskDescription = String(method[pos...].dropFirst())
                } else {
                    task.taskDescription = method.components(separatedBy: "=").last
                }
                
                // Execute the task
                task.resume()
            }
        }
        catch let error as PwgKitError {        // "as PwgKitError" kept for buidling with Xcode 26.3
            JSONManager.logger.error("\(method) failed: \(JSONManager.cause(of: error))")
            throw error
        }
        catch {                                 // "catch" kept for buidling with Xcode 26.3
            let pwgError = PwgKitError.otherError(innerError: error)
            JSONManager.logger.error("\(method) failed: \(JSONManager.cause(of: pwgError))")
            throw pwgError
        }
    }

    /// Status returned by Piwigo in all replies
    private struct ReplyStatus: Decodable {
        let stat: String
    }

    /// Returns the result of a request to which the server replied with an HTTP error:
    /// - the decoded object when this error is a valid state for the method, e.g. an album which is not shared,
    /// - the Piwigo error otherwise, or the HTTP error if the reply is not an error returned by Piwigo,
    ///   e.g. a page returned by a proxy.
    /// The 401 errors remain HTTP errors because they concern the session of the user, not the request.
    internal static
    func result<T: Decodable>(ofErrorReply reply: Data, statusCode: Int, expecting type: T.Type) -> Result<T, PwgKitError> {
        let httpError = PwgKitError.invalidStatusCode(statusCode: statusCode)
        let decoder = JSONDecoder()
        guard statusCode != 401,
              let status = try? decoder.decode(ReplyStatus.self, from: reply), status.stat == "fail"
        else { return .failure(httpError) }
        
        do {
            return .success(try decoder.decode(type, from: reply))
        }
        catch let DecodingError.dataCorrupted(context) {
            return .failure(context.underlyingError as? PwgKitError ?? httpError)
        }
        catch {
            return .failure(httpError)
        }
    }

    /// Names the cause of a failed request without carrying the address of the server or the
    /// content of the request, which the logs collected from a device are not meant to hold.
    /// Only the cases listed here own an associated value, so the default names a case alone.
    fileprivate static
    func cause(of error: PwgKitError) -> String {
        switch error {
        case .invalidStatusCode(statusCode: let code):
            return "HTTP status \(code)"
        case .pwgError(code: let code, msg: let msg):
            return "Piwigo error \(code): \(msg)"
        case .requestFailed(innerError: let urlError):
            return "URL error \(urlError.errorCode)"
        case .decodingFailed:
            return "decoding failed"
        case .otherError(innerError: let innerError):
            return "other error of type \(type(of: innerError))"
        case .fileOperationFailed:
            return "file operation failed"
        case .photoError, .photoResourceError:
            return "Photos error"
        case .videoEncodingError:
            return "video encoding error"
        case .CoreDataError:
            return "Core Data error"
        default:
            return "\(error)"
        }
    }

    fileprivate
    func cleanAndRetryDecoding<T: Decodable & Sendable>(_ jsonData: Data, withDecoder decoder: JSONDecoder, forMethod method: String,
                                                        jsonObjectClientExpectsToReceive: T.Type, error: DecodingError,
                                                        completion: @escaping @Sendable (Result<T, PwgKitError>) -> Void)
    {
        // Log invalid returned data
#if DEBUG
        let dataStr = String(decoding: jsonData, as: UTF8.self)
        JSONManager.logger.notice("\(method) returned the invalid JSON data: \(dataStr)")
#else
        let countsOfBytes = jsonData.count
        JSONManager.logger.notice("\(method) returned \(countsOfBytes) bytes of invalid JSON data.")
#endif
        
        // Store invalid JSON data for helping user
        jsonData.saveInvalidJSON(for: method)
        
        // Try cleaning JSON object
        var cleanData = jsonData
        guard cleanData.extractingBalancedBraces()
        else {
            completion(.failure(.decodingFailed(innerError: error)))
            return
        }
        
        do {
            // Try decoding cleaner JSON object
            let decodedObject = try decoder.decode(T.self, from: cleanData)

            // Return decoded object
            completion(.success(decodedObject))
        }
        catch let error as DecodingError {
            completion(.failure(.decodingFailed(innerError: error)))
        }
        catch let error {
            completion(.failure(.otherError(innerError: error)))
        }
    }
    
    fileprivate
    func httpBody(for paramDict: [String: Any], ofMethod method: String) -> Data?
    {
        // Credentials must be sent unchanged: the server version is not known before logging in
        // and replacing characters would alter the password.
        let sendsCredentials = method == pwgSessionLogin
        
        var urlComponents = URLComponents()
        var queryItems: [URLQueryItem] = []
        for (key, value) in paramDict {
            if let valArray = value as? [NSNumber] {
                let keyArray = key + "[]"
                valArray.forEach { valNum in
                    let queryItem = URLQueryItem(name: keyArray, value: valNum.stringValue)
                    queryItems.append(queryItem)
                }
            }
            else if let valArray = value as? [String] {
                let keyArray = key + "[]"
                valArray.forEach { valStr in
                    // Piwigo supports the standard UTF-8 (4 bytes) since version 17, only the 3-byte UTF-8 before
                    let strToSend = valStr.encodedForServer
                    let encStr = strToSend.addingPercentEncoding(withAllowedCharacters: .pwgURLQueryAllowed) ?? strToSend
                    let queryItem = URLQueryItem(name: keyArray, value: encStr)
                    queryItems.append(queryItem)
                }
            }
            else if let valNum = value as? NSNumber {
                let queryItem = URLQueryItem(name: key, value: valNum.stringValue)
                queryItems.append(queryItem)
            }
            else if let valStr = value as? String, valStr.isEmpty == false {
                // Piwigo supports the standard UTF-8 (4 bytes) since version 17, only the 3-byte UTF-8 before
                let strToSend = sendsCredentials ? valStr : valStr.encodedForServer
                let encStr = strToSend.addingPercentEncoding(withAllowedCharacters: .pwgURLQueryAllowed) ?? strToSend
                let queryItem = URLQueryItem(name: key, value: encStr)
                queryItems.append(queryItem)
            }
            else {
                let queryItem = URLQueryItem(name: key, value: nil)
                queryItems.append(queryItem)
            }
        }
        urlComponents.queryItems = queryItems
        return urlComponents.query?.data(using: .utf8)
    }
}


// MARK: - RFC 3986 allowed characters
extension CharacterSet {
    /// Creates a CharacterSet from RFC 3986 allowed characters.
    ///
    /// https://datatracker.ietf.org/doc/html/rfc3986/#section-2.2
    /// Section 2.2 states that the following characters are "reserved" characters.
    ///
    /// - General Delimiters: ":", "#", "[", "]", "@", "?", "/"
    /// - Sub-Delimiters: "!", "$", "&", "'", "(", ")", "*", "+", ",", ";", "="
    ///
    /// https://datatracker.ietf.org/doc/html/rfc3986/#section-3.4
    /// Section 3.4 states that the "?" and "/" characters should not be escaped to allow
    /// query strings to include a URL. Therefore, all "reserved" characters with the exception of "?" and "/"
    /// should be percent-escaped in the query string.
    ///
    public static let pwgURLQueryAllowed: CharacterSet = {
        let generalDelimitersToEncode = ":#[]@"
        let subDelimitersToEncode = "!$&'()*+,;="
        let encodableDelimiters = CharacterSet(charactersIn: "\(generalDelimitersToEncode)\(subDelimitersToEncode)")

        return CharacterSet.urlQueryAllowed.subtracting(encodableDelimiters)
    }()
}


// MARK: - API Key Management
extension URLRequest
{
    public mutating
    func setAPIKeyHTTPHeader(for method: String) {
        // Piwigo server managing API keys
        // and method not prohibited with API keys?
        guard NetworkVars.shared.usesAPIkeys,
              NetworkVars.shared.apiKeysProhibitedMethods.contains(method) == false
        else { return }
        
        // API key available?
        let publicKey = ServerVars.shared.login
        guard publicKey.isValidPublicKey()
        else { return }
        
        // Set HTTP header from keys
        let secretKey = KeychainUtilities.password(forService: ServerVars.shared.serverPath,
                                                   account: ServerVars.shared.login)
        setValue("\(publicKey):\(secretKey)", forHTTPHeaderField: HTTPAPIKey)
    }
}
