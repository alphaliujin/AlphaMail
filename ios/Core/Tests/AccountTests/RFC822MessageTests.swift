// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
@testable import Account
import Testing

struct RFC822MessageTests {
    @Test func email_parsesHeadersAndUTF8Base64Body() throws {
        let raw: String = [
            "From: =?UTF-8?B?5rWL6K+V5Y+R5Lu25Lq6?= <sender@example.com>",
            "To: recipient@example.com",
            "Subject: =?UTF-8?B?5rWL6K+V5Li76aKY?=",
            "Date: Thu, 06 Nov 2025 21:05:50 +0000",
            "Message-ID: <id@example.com>",
            "Content-Type: text/plain; charset=\"UTF-8\"",
            "Content-Transfer-Encoding: base64",
            "",
            "5L2g5aW9",
            ""
        ].joined(separator: "\r\n")

        let email: Email = try #require(Email(rawMessage: Data(raw.utf8), uid: "uid-1"))

        #expect(email.id == "uid-1")
        #expect(email.subject == "测试主题")
        #expect(email.from.first?.addresses.first?.value == "sender@example.com")
        #expect(email.from.first?.addresses.first?.label == "测试发件人")
        #expect(email.to.first?.addresses.first?.value == "recipient@example.com")
        #expect(email.messageID == ["<id@example.com>"])
        #expect(email.body?.text == "你好")
    }

    @Test func email_decodesGB2312HeadersAndBody() throws {
        let raw: String = [
            "From: =?gb2312?B?w7/I1bj0wOvTyrz+1arSqg==?= <postmaster@eqmail.com>",
            "To: recipient@example.com",
            "Subject: =?gb2312?B?w7/I1bj0wOvTyrz+1arSqg==?=(2026-12-06 12:00:00 +0800)",
            "Date: Sun, 06 Dec 2026 12:00:00 +0800",
            "Message-ID: <gb2312@example.com>",
            "Content-Type: text/html; charset=\"GB2312\"",
            "Content-Transfer-Encoding: base64",
            "",
            "PHA+w7/I1bj0wOvTyrz+1arSqjwvcD4=",
            ""
        ].joined(separator: "\r\n")

        let email: Email = try #require(Email(rawMessage: Data(raw.utf8), uid: "uid-gb2312"))

        #expect(email.subject == "每日隔离邮件摘要(2026-12-06 12:00:00 +0800)")
        #expect(email.from.first?.addresses.first?.label == "每日隔离邮件摘要")
        #expect(email.body?.html(.none) == "<p>每日隔离邮件摘要</p>")
    }

    @Test func email_decodesBareEncodedWordDisplayName() throws {
        let raw: String = [
            "From: =?utf-8?Q?=E7=BB=BF=E7=9B=9F=E4=BD=9C=E4=B8=9A=E5=B9=B3=E5=8F=B0?=",
            "To: recipient@example.com",
            "Subject: Notification",
            "Date: Sun, 06 Dec 2026 12:00:00 +0800",
            "Content-Type: text/plain; charset=\"UTF-8\"",
            "",
            "body",
            ""
        ].joined(separator: "\r\n")

        let email: Email = try #require(Email(rawMessage: Data(raw.utf8), uid: "uid-bare"))
        let from: EmailAddress = try #require(email.from.first?.addresses.first)

        #expect(from.label == nil)
        #expect(from.value == "绿盟作业平台")
        #expect(from.description == "绿盟作业平台")
    }

    @Test func email_decodesQuotedBareEncodedWordDisplayName() throws {
        let raw: String = [
            "From: \"=?GBK?Q?=D1=A7=D4=B1=C0=CF=CA=A6?=",
            "To: recipient@example.com",
            "Subject: Notification",
            "Date: Sun, 06 Dec 2026 12:00:00 +0800",
            "Content-Type: text/plain; charset=\"UTF-8\"",
            "",
            "body",
            ""
        ].joined(separator: "\r\n")

        let email: Email = try #require(Email(rawMessage: Data(raw.utf8), uid: "uid-quoted"))
        let from: EmailAddress = try #require(email.from.first?.addresses.first)

        #expect(from.value == "学员老师")
    }

    @Test func email_parsesFoldedContentType() throws {
        let raw: String = [
            "From: sender@example.com",
            "To: recipient@example.com",
            "Subject: Folded",
            "Date: Sun, 06 Dec 2026 12:00:00 +0800",
            "MIME-Version: 1.0",
            "Content-Type: multipart/mixed; ",
            "\tboundary=\"----=_Part_25316_281585506.1796177104153\"",
            "",
            "------=_Part_25316_281585506.1796177104153",
            "Content-Type: text/html; charset=UTF-8",
            "Content-Transfer-Encoding: base64",
            "",
            "PHA+aGk8L3A+",
            "------=_Part_25316_281585506.1796177104153--",
            ""
        ].joined(separator: "\r\n")

        let email: Email = try #require(Email(rawMessage: Data(raw.utf8), uid: "uid-folded"))

        #expect(email.body?.html(.none) == "<p>hi</p>")
        #expect(email.body?.text == nil)
    }

    @Test func email_decodesMultipartWith8bitTextAndAttachment() throws {
        let raw: String = [
            "From: est-shouquan@esafenet.com",
            "To: recipient@example.com",
            "Subject: =?utf-8?b?W+aOiOadg+ezu+e7n13llK7liY3mtYvor5Xoh6rliqjljJbnlLPor7fml6Xlv5c=?=",
            "Date: Tue, 01 Dec 2026 09:30:10 +0800",
            "Message-ID: <8bit@example.com>",
            "MIME-Version: 1.0",
            "Content-Type: multipart/mixed; boundary=\"===============3391271747129619195==\"",
            "",
            "--===============3391271747129619195==",
            "Content-Type: text/plain; charset=\"utf-8\"",
            "Content-Transfer-Encoding: 8bit",
            "",
            "你好：附件为上月售前测试自动化申请日志，请查收。",
            "--===============3391271747129619195==",
            "Content-Type: application/vnd.ms-excel; name=\"log.xls\"",
            "Content-Transfer-Encoding: base64",
            "Content-Disposition: attachment;",
            " filename*=utf-8''%E6%8E%88%E6%9D%83%E7%94%B3%E8%AF%B7%E6%97%A5%E5%BF%97%E8%A1%A8-2026-12-01%2009%3A30%3A09.xls",
            "",
            "0M8R4KGxGuE=",
            "--===============3391271747129619195==--",
            ""
        ].joined(separator: "\r\n")

        let email: Email = try #require(Email(rawMessage: Data(raw.utf8), uid: "uid-8bit"))

        #expect(email.subject == "[授权系统]售前测试自动化申请日志")
        #expect(email.body?.text == "你好：附件为上月售前测试自动化申请日志，请查收。")
        #expect(email.body?.attachments.count == 1)
        #expect(email.body?.attachments.first?.contentDisposition.file?.filename == "授权申请日志表-2026-12-01 09:30:09.xls")
    }

    @Test func email_usesContentTypeNameForAttachmentFilenames() throws {
        let raw: String = [
            "From: ct_rsv@biz.ctrip.com",
            "To: recipient@example.com",
            "Subject: Flight",
            "Date: Wed, 25 Nov 2026 20:19:46 +0800",
            "Message-ID: <ctrip@example.com>",
            "MIME-Version: 1.0",
            "Content-Type: multipart/mixed; boundary=\"ctrip\"",
            "",
            "--ctrip",
            "Content-Type: text/plain; charset=\"utf-8\"",
            "",
            "body",
            "--ctrip",
            "Content-Type: application/pdf; name=\"Order Information.pdf\"",
            "Content-Transfer-Encoding: base64",
            "",
            "JVBERi0=",
            "--ctrip",
            "Content-Type: application/pdf;",
            " name=\"=?UTF-8?B?SXRpbmVyYXJ5LeWImOi/myAxMeaciDI35pelIOa3seWcsy3ljZfkuqwucGRm?=\"",
            "Content-Transfer-Encoding: base64",
            "",
            "JVBERi0=",
            "--ctrip--",
            ""
        ].joined(separator: "\r\n")

        let email: Email = try #require(Email(rawMessage: Data(raw.utf8), uid: "uid-ctrip"))
        let names: [String?] = (email.body?.attachments ?? []).map { $0.contentDisposition.file?.filename }

        #expect(names == ["Order Information.pdf", "Itinerary-刘进 11月27日 深圳-南京.pdf"])
    }

    @Test func serverProtocol_pop3UsesPort995() {
        #expect(ServerProtocol.pop3.defaultPort == 995)
    }
}
