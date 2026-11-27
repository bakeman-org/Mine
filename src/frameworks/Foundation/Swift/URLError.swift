// SPDX-License-Identifier: MIT
@_exported import Foundation

public struct URLError: _BridgedStoredNSError {
    public let _nsError: NSError
    public init(_nsError error: NSError) { _nsError=error }
    public static var errorDomain: String { NSURLErrorDomain as String }
    public struct Code: RawRepresentable, Hashable, _ErrorCodeProtocol {
        public typealias _ErrorType = URLError
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue=rawValue }
        public static let unknown=Self(rawValue:-1), cancelled=Self(rawValue:-999), badURL=Self(rawValue:-1000),
            timedOut=Self(rawValue:-1001), unsupportedURL=Self(rawValue:-1002), cannotFindHost=Self(rawValue:-1003),
            cannotConnectToHost=Self(rawValue:-1004), networkConnectionLost=Self(rawValue:-1005), dnsLookupFailed=Self(rawValue:-1006),
            httpTooManyRedirects=Self(rawValue:-1007), resourceUnavailable=Self(rawValue:-1008), notConnectedToInternet=Self(rawValue:-1009),
            redirectToNonExistentLocation=Self(rawValue:-1010), badServerResponse=Self(rawValue:-1011), userCancelledAuthentication=Self(rawValue:-1012),
            userAuthenticationRequired=Self(rawValue:-1013), zeroByteResource=Self(rawValue:-1014), cannotDecodeRawData=Self(rawValue:-1015),
            cannotDecodeContentData=Self(rawValue:-1016), cannotParseResponse=Self(rawValue:-1017), appTransportSecurityRequiresSecureConnection=Self(rawValue:-1022),
            fileDoesNotExist=Self(rawValue:-1100), fileIsDirectory=Self(rawValue:-1101), noPermissionsToReadFile=Self(rawValue:-1102),
            dataLengthExceedsMaximum=Self(rawValue:-1103), secureConnectionFailed=Self(rawValue:-1200), serverCertificateHasBadDate=Self(rawValue:-1201),
            serverCertificateUntrusted=Self(rawValue:-1202), serverCertificateHasUnknownRoot=Self(rawValue:-1203), serverCertificateNotYetValid=Self(rawValue:-1204),
            clientCertificateRejected=Self(rawValue:-1205), clientCertificateRequired=Self(rawValue:-1206)
    }
}
