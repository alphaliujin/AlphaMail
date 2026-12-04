// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import NIOCore
import NIOIMAP

/// Identify this client to the server, as described in RFC 2971.
struct IDCommand: IMAPCommand {

    // MARK: IMAPCommand
    typealias Result = Void
    typealias Handler = IDHandler

    var name: String { "id" }

    func tagged(_ tag: String) -> NIOIMAPCore.TaggedCommand {
        TaggedCommand(
            tag: Command.Tag(stringLiteral: tag),
            command: .id([
                "name": "AlphaMail",
                "version": "1.0",
                "vendor": "AlphaMail"
            ])
        )
    }
}

/// Completes when the server acknowledges the `ID` command, ignoring its untagged `ID` response.
class IDHandler: IMAPCommandHandler, @unchecked Sendable {

    // MARK: IMAPCommandHandler
    typealias InboundIn = Response
    typealias InboundOut = Response
    typealias Result = Void

    var clientBug: String? = nil
    let promise: EventLoopPromise<Void>
    let tag: String

    required init(tag: String, promise: EventLoopPromise<Void>) {
        self.promise = promise
        self.tag = tag
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let response: Response = unwrapInboundIn(data)
        clientBug = response.clientBug
        switch response {
        case .tagged(let taggedResponse):
            switch taggedResponse.state {
            case .bad(let text), .no(let text):
                promise.fail(IMAPError.commandFailed(text.text))
            case .ok:
                promise.succeed(())
            }
        default:
            break
        }
        context.fireChannelRead(data)
    }
}
