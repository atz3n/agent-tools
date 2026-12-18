#!/usr/bin/env python3
"""pia port forwarding — the two hops between a host port and a session's loopback.

Roles:

  pia-portfwd multiplex <port>
      Runs inside the session's network namespace (docker exec). Listens on
      <port>; every accepted connection's first line is a decimal target port,
      after which the connection is piped to 127.0.0.1:<target-port>.

  pia-portfwd sidecar <upstream-host> <upstream-port> <listen:target> [...]
      Runs in the published sidecar container. Listens on each <listen> port
      (the engine publishes the host port there); every accepted connection
      dials <upstream-host>:<upstream-port>, sends "<target>\\n", then pipes.

The handshake exists because a published container cannot join the session's
network namespace and the session's loopback is unreachable from outside it.
A first line of "PING" is answered "PONG" and closes — the health probe that
lets 'pia' tell its own multiplexer from any other listener on the port.
No timeouts, no retries: any dial or handshake failure closes both ends.
"""

import socket
import sys
import threading

BUFSIZE = 65536


def read_chunk(source):
    if hasattr(source, "read1"):
        return source.read1(BUFSIZE)
    return source.recv(BUFSIZE)


def pipe(source, sink):
    try:
        while True:
            data = read_chunk(source)
            if not data:
                break
            sink.sendall(data)
    except OSError:
        pass
    finally:
        try:
            sink.shutdown(socket.SHUT_WR)
        except OSError:
            pass


def relay(left, right):
    threading.Thread(target=pipe, args=(left, right), daemon=True).start()
    pipe(right, left)


def relay_handoff(read_source, write_sink, upstream):
    threading.Thread(target=pipe, args=(read_source, upstream), daemon=True).start()
    pipe(upstream, write_sink)


def close_quietly(*socks):
    for sock in socks:
        try:
            sock.close()
        except OSError:
            pass


def bind_listen(port):
    server = socket.socket()
    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    server.bind(("0.0.0.0", port))
    server.listen(64)
    return server


def parse_handshake(line):
    text = line.strip().decode("ascii", "replace")
    if not text.isdigit():
        return None
    port = int(text)
    if not 1 <= port <= 65535:
        return None
    return port


def serve_multiplex(server):
    while True:
        conn, _ = server.accept()
        threading.Thread(target=handle_multiplex_conn, args=(conn,), daemon=True).start()


def handle_multiplex_conn(conn):
    stream = conn.makefile("rb")
    line = stream.readline(64)
    if line in (b"PING\n", b"PING\r\n"):
        try:
            conn.sendall(b"PONG\n")
        except OSError:
            pass
        close_quietly(stream, conn)
        return
    target = parse_handshake(line) if line and len(line) < 64 else None
    if target is None:
        close_quietly(stream, conn)
        return
    try:
        upstream = socket.create_connection(("127.0.0.1", target))
    except OSError:
        close_quietly(stream, conn)
        return
    relay_handoff(stream, conn, upstream)
    close_quietly(stream, conn, upstream)


def accept_loop(server, handler):
    while True:
        conn, _ = server.accept()
        threading.Thread(target=handler, args=(conn,), daemon=True).start()


def handle_sidecar_conn(conn, target_port, upstream_host, upstream_port):
    try:
        upstream = socket.create_connection((upstream_host, upstream_port))
    except OSError:
        close_quietly(conn)
        return
    try:
        upstream.sendall(b"%d\n" % target_port)
    except OSError:
        close_quietly(conn, upstream)
        return
    relay(conn, upstream)
    close_quietly(conn, upstream)


def main(argv):
    if len(argv) < 3:
        print("usage: pia-portfwd multiplex <port>", file=sys.stderr)
        print("       pia-portfwd sidecar <host> <port> <listen:target> [...]", file=sys.stderr)
        return 2

    role, args = argv[1], argv[2:]
    try:
        if role == "multiplex":
            serve_multiplex(bind_listen(int(args[0])))
            return 0

        if role == "sidecar" and len(args) >= 3:
            host, mux_port, pairs = args[0], int(args[1]), args[2:]
            listeners = []
            for pair in pairs:
                listen_port, target_port = (int(part) for part in pair.split(":"))
                listeners.append((bind_listen(listen_port), target_port))
            for server, target_port in listeners:
                handler = lambda conn, tp=target_port: handle_sidecar_conn(conn, tp, host, mux_port)
                threading.Thread(target=accept_loop, args=(server, handler), daemon=True).start()
            threading.Event().wait()
            return 0
    except ValueError as err:
        print("pia-portfwd: bad argument: %s" % err, file=sys.stderr)
        return 2
    except OSError as err:
        print("pia-portfwd: %s" % err, file=sys.stderr)
        return 1

    print("pia-portfwd: unknown role %r" % role, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
