import Foundation

nonisolated struct EmojiSearchIssue: Error, Sendable, Equatable {
  enum Kind: Sendable, Equatable {
    case unreadableCredential
    case rejectedCredential
    case insufficientPermission
    case quotaExceeded, billingProblem
    case signIn, planPermission, planLimit, planRestricted, planConfiguration, connectionStorage
    case rateLimited
    case offline
    case timedOut
    case inputTooLong
    case modelNotInstalled
    case modelUnavailable
    case malformedResponse
    case refusal
    case unavailable

    var requiresBillingReview: Bool { self == .quotaExceeded || self == .billingProblem }
  }

  struct Diagnostic: Equatable, Sendable {
    enum Shape: Sendable { case structured, detail, event, other }
    let status: Int?
    let shape: Shape
    let code: String?
    let requestID: String?
  }

  var diagnostic: Diagnostic?
  let kind: Kind
  let retryAt: Date?

  init(_ kind: Kind, retryAt: Date? = nil) {
    self.kind = kind
    self.retryAt = retryAt
  }

  var blocksConnection: Bool {
    switch kind {
    case .rejectedCredential, .insufficientPermission, .quotaExceeded, .billingProblem,
      .signIn, .planPermission, .planLimit, .planRestricted, .planConfiguration:
      true
    default: false
    }
  }

  static func from(_ error: any Error) -> Self {
    if let issue = error as? Self { return issue }
    if let auth = error as? ChatGPTAuthError {
      switch auth {
      case .keychain: return Self(.connectionStorage)
      case .invalidGrant, .invalidIdentity, .changedAccount, .invalidClient: return Self(.signIn)
      default: return Self(.unavailable)
      }
    }
    if let error = error as? EmojiOnlineSearchError {
      switch error {
      case .invalidInput: return Self(.inputTooLong)
      case .httpStatus(401): return Self(.rejectedCredential)
      case .httpStatus(403): return Self(.insufficientPermission)
      case .httpStatus(404), .unexpectedModel: return Self(.modelUnavailable)
      case .httpStatus(429): return Self(.rateLimited)
      case .rateLimited(let date): return Self(.rateLimited, retryAt: date)
      case .timedOut: return Self(.timedOut)
      case .offline: return Self(.offline)
      case .refusal: return Self(.refusal)
      case .malformedResponse, .incompleteResponse, .noValidMatches, .responseTooLarge:
        return Self(.malformedResponse)
      default: return Self(.unavailable)
      }
    }
    if let error = error as? URLError {
      switch error.code {
      case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
        return Self(.offline)
      case .timedOut: return Self(.timedOut)
      default: return Self(.unavailable)
      }
    }
    return Self(.unavailable)
  }
}
