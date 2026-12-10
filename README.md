# Quiver

A socket layer for Jello, after xsockets; a transport moves bytes, a framer decides when a whole packet has arrived, and a handler acts on it.

**Version:** 0.1.0

## Services

A `quiver.Sockets.Service<P, M>` is what a server or client does with each connection, whatever the transport:

- `frame` finds the frames in the stream (see Framing).
- `decode` turns a frame into a packet `P`. It is total: it never throws, so a malformed packet is a case of `P`, such as jello-packet's `HeaderResult`, and the session decides what it means.
- `open(peer, process)` opens the connection's `Session<P, M>`, given the `Peer` (`host`, `port`, `localHost`, `localPort`) and the handle of the process the session runs in. Any process can send that handle an `M`.

A session's `packet` handler gets each packet in the order the peer sent them, and its `message` handler each `M` sent to the session. Each returns an `Action`: `Continue`, `Reply(data)` to send `data` to the peer first, or `Close`.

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

`quiver.Tcp.serveTcp(host, port, service, ?tls, ?handshakeMs)` runs a `quiver.Sockets.Service` over TCP, or TLS when given a `std.net.Tls` server configuration. Each connection gets a process of its own, which runs its TLS handshake within `handshakeMs` (10 s by default), opens a session, and then handles every whole frame of each read before reading again, and messages from other processes as they come. A handler returns `Continue`, `Reply(data)` or `Close`; one that throws ends its connection alone, unreported. A failed accept, as when descriptors run out, is retried after a pause rather than ending the server. The returned `Server` has `port()` and `stop()`, which ends every connection.

`quiver.Tcp.dial(host, port, service, ?tls, ?timeoutMs)` is the client side: it connects, and runs the TLS handshake when given a `std.net.Tls` client configuration, each within `timeoutMs` (10 s by default), throwing if either fails. It then runs the same connection loop in a process of its own and returns that process; sending it a message is how outbound traffic reaches the session.

## Datagram servers

`quiver.Udp.serveUdp(host, port, service, readers = 1, idleMs = 30000, maxSessions = 10000)` runs the same `Service` over UDP. Each reader process owns one socket; more than one binds shared sockets on the port, which Linux spreads peers across and BSD and macOS may not. A peer's session opens on its first datagram, every whole frame in a datagram is handled in order, and a `Reply` goes back to that peer. The process handle a session is given reaches that session alone. A session ends when its handler asks to `Close`, its datagram is malformed or its handler throws, which leaves the other peers' sessions running, or when its peer has been silent for `idleMs`. An error that ends a session is not reported. Each reader keeps at most `maxSessions` sessions and drops a new peer's datagrams while it has that many. An empty datagram is a frame when the service frames with `whole`.

## Install

Simply add the following in your project's `jello.json`:

```json
"dependencies": { "quiver": "0.1.0" }
```

Its modules are under `quiver`: `quiver.Framer`, `quiver.Sockets`, `quiver.Tcp`, `quiver.Udp` and `quiver.Meta`, whose `version()` gives `"0.1.0"`.

## Development

```sh
./test.sh       # runs the tests; -v and --run NAME go to the test binary
```

Requires Jello `0.2.1` or above.

## Licence

quiver is under the BSD 3-Clause licence.
