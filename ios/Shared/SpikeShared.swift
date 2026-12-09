import Foundation

/// SPIKE 2 (lead, 9 Dec): a free Apple ID cannot get the App Group entitlement, so the app
/// serves its state on 127.0.0.1 and the keyboard (Full Access = network) polls it. Throwaway.
enum SpikeShared {
    static let scheme = "whisperspike"
    static let port: UInt16 = 48123
    static let stateURL = URL(string: "http://127.0.0.1:\(port)/state")!
    static let requestURL = URL(string: "http://127.0.0.1:\(port)/request")!
}
