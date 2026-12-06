// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import MIME
import Foundation
import Testing

struct CharacterSetTests {
    @Test func ascii() {
        #expect(CharacterSet.ascii.rawValue == "US-ASCII")
    }

    @Test func descriptionInit() throws {
        #expect(try CharacterSet("ISO-8859-1").rawValue == "ISO-8859-1")
        #expect(try CharacterSet().rawValue == "US-ASCII")
        #expect(try CharacterSet("utf-8").rawValue == "UTF-8")
        #expect(throws: MIMEError.self) {
            try CharacterSet("UTF-16🌐")
        }
    }
}

extension CharacterSetTests {
    @Test func iso8859() {
        #expect(CharacterSet.iso8859.rawValue == "ISO-8859-1")
    }

    @Test func utf8() {
        #expect(CharacterSet.utf8.rawValue == "UTF-8")
    }
}

extension CharacterSetTests {
    @Test func rawValueInit() {
        #expect(CharacterSet(rawValue: "utf-8")?.rawValue == "UTF-8")
        #expect(CharacterSet(rawValue: "") == nil)
    }
}

extension CharacterSetTests {
    @Test func encoding() throws {
        let bytes: Data = Data([0xC3, 0xBF, 0xC8, 0xD5, 0xB8, 0xF4, 0xC0, 0xEB, 0xD3, 0xCA, 0xBC, 0xFE, 0xD5, 0xAA, 0xD2, 0xAA])
        #expect(String(data: bytes, encoding: try #require(CharacterSet("GB2312").encoding)) == "每日隔离邮件摘要")
        #expect(try CharacterSet("UTF-8").encoding == .utf8)
        #expect(CharacterSet(rawValue: "x-not-a-charset")?.encoding == nil)
    }
}
