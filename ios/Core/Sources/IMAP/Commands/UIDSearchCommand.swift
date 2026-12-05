// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import NIOCore
import NIOIMAP

// Search the selected mailbox by UID
struct UIDSearchCommand: IMAPCommand {
    let key: SearchKey
    let charset: CharacterSetName?

    init(key: SearchKey, charset: CharacterSetName? = nil) {
        self.key = key
        self.charset = charset
    }

    // MARK: IMAPCommand
    typealias Result = [UID]
    typealias Handler = SearchHandler

    var name: String { "search" }

    func tagged(_ tag: String) -> NIOIMAPCore.TaggedCommand {
        TaggedCommand(
            tag: Command.Tag(stringLiteral: tag),
            command: .uidSearch(key: key, charset: charset, returnOptions: [])
        )
    }
}

class SearchHandler: IMAPCommandHandler, @unchecked Sendable {
    var identifiers: [UID] = []

    // MARK: IMAPCommandHandler
    typealias InboundIn = Response
    typealias InboundOut = Response
    typealias Result = [UID]

    var clientBug: String? = nil
    let promise: EventLoopPromise<Result>
    let tag: String

    required init(tag: String, promise: EventLoopPromise<Result>) {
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
                promise.succeed(identifiers)
            }
        case .untagged(let payload):
            switch payload {
            case .mailboxData(.search(let identifiers, _)):
                self.identifiers.append(contentsOf: identifiers.map { UID($0) })
            default:
                break
            }
        default:
            break
        }
        context.fireChannelRead(data)
    }
}
