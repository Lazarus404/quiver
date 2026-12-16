# Quiver

A socket layer for Jello, after xsockets; a transport moves bytes, a framer decides when a whole packet has arrived, and a handler acts on it.

**Version:** 0.1.0

## Services

A `quiver.Sockets.Service<P, M>` is what a server or client does with each connection, whatever the transport:

- `frame` finds the frames in the stream (see Framing).
- `decode` turns a frame into a packet `P`. It is total: it never throws, so a malformed packet is a case of `P`, such as jello-packet's `HeaderResult`, and the session decides what it means.
- `open(peer, process)` opens the connection's `Session<P, M>`, given the `Peer` (`ip`, `port`, `localIp`, `localPort`, the addresses as the bytes `std.net.Ip` parses and formats) and the handle of the process the session runs in. Any process can send that handle an `M`.

`quiver.Sockets.acceptEach(source, accept, start, ?config)` is the acceptor the stream and DTLS servers share: a process that waits on `source`, calls `accept` for each connection, starts it with `start` in a process of its own, in a scope that ends with the acceptor, and waits out a failed accept rather than ending. Each configuration sent to it is given to `accept` and `start` for the connections it takes from then on. A server over another transport can use it too.

A session's `packet` handler gets each packet in the order the peer sent them, and its `message` handler each `M` sent to the session. Each returns an `Action`: `Continue`, `Reply(data)` to send `data` to the peer first, or `Close`.

A session's `close`, when it has one, runs once when the session ends, however it does: its peer closes or goes idle, a handler asks to `Close` or throws, or the server stops. It runs where the handlers do, the connection's process or, for UDP, its reader's, after the last handler, and what it throws is ignored. When the server stops it runs as an exit cleanup, so it must not wait, and the sessions of one UDP reader share that cleanup's budget of 100,000 reductions. A session's `holds`, when it has one, is asked each time the session has been idle for its server's idle limit, and while it answers true the session stays open, as a TURN session does while its allocation lives. A session's `arrived`, when it has one, is told each plain UDP datagram's `Arrival`, its `ttl` (IPv4 TTL or IPv6 hop limit) and `tos` (IPv4 TOS or IPv6 traffic class), each -1 where the platform gives none, before the datagram's packets are handled; a stream or DTLS connection never calls it. Each may be `null`.

```jello
import type { Process } from std.concurrent.Process;
import { lengthPrefixed } from quiver.Framer;
import type { Peer, Service, Session } from quiver.Sockets;
import { Action } from quiver.Sockets;
import { serveTcp } from quiver.Tcp;

// Echoes each length-prefixed frame back to its sender.
let echo: Service<Bytes, Bytes> = {
  frame: lengthPrefixed(2),
  decode: fn(frame: Bytes): Bytes { frame },
  open: fn(peer: Peer, self: Process<Bytes>): Session<Bytes, Bytes> {
    {
      packet: fn(frame: Bytes): Action { Action.Reply(frame) },
      message: fn(_: Bytes): Action { Action.Close },
      close: null,
      holds: null,
      arrived: null,
    }
  },
};

let server = serveTcp("127.0.0.1", 0, echo);
server.port();  // the port chosen
server.stop();
```

## Framing

`quiver.Framer` splits the chunks a stream delivers into frames. A `Frame` is a function over the buffered bytes that gives the first frame's length, `0` while more bytes are needed to tell, or a negative value for malformed bytes. A frame may give its length as soon as its header is known, before its body has arrived, so a frame spread over many reads is joined once, when its last bytes come.

```jello
import { Framer, lengthPrefixed } from quiver.Framer;

let framer = new Framer(lengthPrefixed(2));
framer.push("\x00\x03ab");
framer.push("c\x00\x01d");
framer.next();  // "\x00\x03abc"
framer.next();  // "\x00\x01d"
framer.next();  // null
```

- `whole` makes each pushed chunk, such as a datagram, one frame.
- `lengthPrefixed(size = 2, includesHeader = false)` reads a big-endian length of 1, 2 or 4 bytes.
- Any other framing is a function, such as jello-packet's `packet.Stun.frameLength` for STUN and TURN ChannelData.
- `new Framer(frame, max = 1048576)` throws once more than `max` bytes wait, or a frame says it is longer.

## Stream servers

`quiver.Tcp.serveTcp(host, port, service, ?tls, ?handshakeMs, ?limit)` runs a `quiver.Sockets.Service` over TCP, or TLS when given a `std.net.Tls` server configuration. Each connection gets a process of its own, which runs its TLS handshake within `handshakeMs` (10 s by default), opens a session, and then handles every whole frame of each read before reading again, and messages from other processes as they come. A handler returns `Continue`, `Reply(data)` or `Close`; one that throws ends its connection alone, unreported. A failed accept, as when descriptors run out, is retried after a pause rather than ending the server. The returned `Server` has `port()`, `stop()`, which ends every connection, and `reconfigure(config)`, which gives a TLS server a new configuration, such as a renewed certificate, for the connections it accepts from then on; those already open keep theirs, and a plain TCP server ignores it.

`quiver.Tcp.dial(host, port, service, ?tls, ?timeoutMs)` is the client side: it connects, and runs the TLS handshake when given a `std.net.Tls` client configuration, each within `timeoutMs` (10 s by default), throwing if either fails. It then runs the same connection loop in a process of its own and returns that process; sending it a message is how outbound traffic reaches the session.

## Datagram servers

`quiver.Udp.serveUdp(host, port, service, readers = 1, idleMs = 30000, maxSessions = 10000, ?limit)` runs the same `Service` over UDP. Each reader process owns one socket; more than one binds shared sockets on the port, which Linux spreads peers across and BSD and macOS may not. A peer's session opens on its first datagram, every whole frame in a datagram is handled in order, and a `Reply` goes back to that peer. The process handle a session is given reaches that session alone. A session ends when its handler asks to `Close`, its datagram is malformed or its handler throws, which leaves the other peers' sessions running, or when for `idleMs` its peer has sent nothing and it has been handed no message, so a session that only sends to its peer stays open. An error that ends a session is not reported. Each reader keeps at most `maxSessions` sessions and drops a new peer's datagrams while it has that many. An empty datagram is a frame when the service frames with `whole`.

## DTLS servers

`quiver.Dtls.serveDtls(host, port, service, config, handshakeMs = 10000, idleMs = 30000, ?limit)` runs the same `Service` over DTLS, given a `std.net.Dtls` server configuration. Its listener, bound shared, answers each client's first hello with a cookie and keeps nothing for it; a client that returns a valid one gets a socket connected to it and a process of its own, which finishes the handshake within `handshakeMs` and then runs the session as a TCP connection's runs. Every whole frame in a record is handled in order, and each `Reply` is a record of its own; one of no bytes sends nothing, since DTLS has no empty record. A session ends when its client closes, sends nothing and the session is handed no message for `idleMs`, since UDP never says a peer has gone, a handler asks to `Close`, or a record is malformed or a handler throws, which is not reported. `reconfigure(config)` on its `Server` gives it a new configuration for the clients it accepts from then on, leaving open sessions as they are. A DTLS server cannot run on Windows, where the shared sockets it needs cannot be bound; `serveDtls` throws there.

`quiver.Dtls.dialDtls(host, port, service, config, timeoutMs = 10000, ?idleMs)` is the client side: it connects and runs the handshake within `timeoutMs`, throwing if either fails, then runs the same session loop in a process of its own and returns that process, as `quiver.Tcp.dial` does. Its session ends when for `idleMs` the server sends nothing and the session is handed no message, or never for that reason when it is null. Clients work on Windows too.

## Request limits

A server given a `quiver.Sockets.Limit<P>` `{ window, max, counts }` as its `limit` drops the packets `counts` picks out once one IP has sent `max` of them within a fixed window of `window` milliseconds, until the next window. `counts` sees each decoded packet, and those it passes over are never limited, so a TURN service can count only STUN requests and leave relayed media alone. A dropped packet goes unanswered and leaves its session open; on UDP it still opens its peer's session, if there is none, and counts as the peer being heard from. On UDP each reader counts every IP it hears from; TCP, TLS and DTLS count each connection apart, so an IP with several connections has a budget on each. A server throws if `window` or `max` is less than 1.

## Install

Simply add the following in your project's `jello.json`:

```json
"dependencies": { "quiver": "0.1.0" }
```

Its modules are under `quiver`: `quiver.Framer`, `quiver.Sockets`, `quiver.Tcp`, `quiver.Udp`, `quiver.Dtls` and `quiver.Meta`, whose `version()` gives `"0.1.0"`.

## Development

```sh
./test.sh       # runs the tests; -v and --run NAME go to the test binary
```

Requires Jello `0.2.3` or above.

## Example and Benchmarks

`examples/stun_server.jello` serves loopback STUN Binding requests over UDP and TCP on one
`Service`, using `packet.Stun.frameLength`, `decodeHeader`, and `encodeHeader`, and over DTLS on
port 5349 (RFC 7350) when given a PEM certificate chain and key. quiver itself does not depend on
jello-packet, so the example takes it from a sibling checkout:

```sh
jelloc run --path src --path ../jello-packet/src examples/stun_server.jello 3478 cert.pem key.pem
```

`./bench.sh` runs quiver's TCP and UDP echo workloads. Compare their `ms=N` output with the raw
`std.net` counterparts in `jello-lang/tests/bench/concurrency/jello/` on the same machine and
scheduler count; results are intentionally not checked in because they are machine-dependent.

## Licence

quiver is under the BSD 3-Clause licence.
