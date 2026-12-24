import Testing
@testable import UniCore

@Suite struct PadPairingTests {
    @Test func fingerprintVectors() {
        #expect(PadPairing.fingerprint("0123456789abcdef0123456789abcdef") == "3eb1bd43")
        #expect(PadPairing.fingerprint("ffffffffffffffffffffffffffffffff") == "35230248")
    }

    @Test func parsesPairingAddress() {
        #expect(PadPairing.parse(" http://192.168.1.5:8770/?token=abc\n") == .init(host: "192.168.1.5", port: 8770, token: "abc"))
        #expect(PadPairing.parse("http://mac.local/?token=abc")?.port == 8770)
        for bad in ["", "abc", "http://192.168.1.5:8770/", "http://192.168.1.5:8770/?token=", "https://example.com/?token=a",
                    "unireader://open?ex=1", "http://:8770/?token=a", "http://a:0/?token=a", "http://a:65535/?token=a"] {
            #expect(PadPairing.parse(bad) == nil, "\(bad)")
        }
    }
}
