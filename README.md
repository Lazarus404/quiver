# Quiver

A socket layer for Jello, after xsockets; a transport moves bytes, a framer decides when a whole packet has arrived, and a handler acts on it.

**Version:** 0.1.0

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

`quiver.Tcp.serveTcp(host, port, service, ?tls, ?handshakeMs)` runs a `quiver.Sockets.Service` over TCP, or TLS when given a `std.net.Tls` server configuration. Each connection gets a process of its own, which runs its TLS handshake within `handshakeMs` (10 s by default), opens a session, and then handles every whole frame of each read before reading again, and messages from other processes as they come. A handler returns `Continue`, `Reply(data)` or `Close`. The returned `Server` has `port()` and `stop()`, which ends every connection.

## Install

The package is not published yet. Use it from a checkout, through `package_paths` in your project's `jello.json`:

```json
"dependencies": { "quiver": "0.1.0" },
"package_paths": ["path/to/the/directory/holding/quiver"]
```

Its modules are under `quiver`, as `quiver.Framer` and `quiver.Meta`.

## Development

```sh
./test.sh       # runs the tests; -v and --run NAME go to the test binary
```

Requires Jello `0.2.0` or above.
