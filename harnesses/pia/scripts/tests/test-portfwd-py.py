#!/usr/bin/env python3
"""Unit tests for docker/pia/portfwd.py — handshake demux over loopback sockets, no Docker."""

import importlib.util
import os
import socket
import threading
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "..", "..", "docker", "pia", "portfwd.py")

_spec = importlib.util.spec_from_file_location("pia_portfwd", SCRIPT)
portfwd = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(portfwd)


def bound_server():
    server = socket.socket()
    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    server.bind(("127.0.0.1", 0))
    server.listen(16)
    return server


def spawn(server, handler):
    thread = threading.Thread(target=portfwd.accept_loop, args=(server, handler), daemon=True)
    thread.start()
    return server.getsockname()[1]


def echo_handler(conn):
    try:
        while data := conn.recv(4096):
            conn.sendall(data)
    except OSError:
        pass
    finally:
        portfwd.close_quietly(conn)


def open_client(port):
    conn = socket.create_connection(("127.0.0.1", port))
    conn.settimeout(5)
    return conn


class ParseHandshakeTest(unittest.TestCase):
    def test_valid(self):
        self.assertEqual(portfwd.parse_handshake(b"3000\n"), 3000)

    def test_out_of_range(self):
        self.assertIsNone(portfwd.parse_handshake(b"0\n"))
        self.assertIsNone(portfwd.parse_handshake(b"65536\n"))

    def test_not_a_port(self):
        self.assertIsNone(portfwd.parse_handshake(b"abc\n"))
        self.assertIsNone(portfwd.parse_handshake(b"1:2\n"))
        self.assertIsNone(portfwd.parse_handshake(b"\xff\n"))


class MultiplexerTest(unittest.TestCase):
    def test_demuxes_to_target(self):
        target = spawn(bound_server(), echo_handler)
        mux = bound_server()
        threading.Thread(target=portfwd.serve_multiplex, args=(mux,), daemon=True).start()
        conn = open_client(mux.getsockname()[1])
        conn.sendall(b"%d\n" % target)
        conn.sendall(b"hello")
        self.assertEqual(conn.recv(4096), b"hello")
        conn.close()

    def test_ping_healthcheck(self):
        mux = bound_server()
        threading.Thread(target=portfwd.serve_multiplex, args=(mux,), daemon=True).start()
        conn = open_client(mux.getsockname()[1])
        conn.sendall(b"PING\n")
        self.assertEqual(conn.recv(8), b"PONG\n")
        self.assertEqual(conn.recv(8), b"")
        conn.close()

    def test_invalid_handshake_closes(self):
        mux = bound_server()
        threading.Thread(target=portfwd.serve_multiplex, args=(mux,), daemon=True).start()
        conn = open_client(mux.getsockname()[1])
        conn.sendall(b"junk\n")
        self.assertEqual(conn.recv(4096), b"")
        conn.close()

    def test_dead_target_closes(self):
        dead = bound_server().getsockname()[1]
        mux = bound_server()
        threading.Thread(target=portfwd.serve_multiplex, args=(mux,), daemon=True).start()
        conn = open_client(mux.getsockname()[1])
        conn.sendall(b"%d\n" % dead)
        self.assertEqual(conn.recv(4096), b"")
        conn.close()

    def test_bytes_after_handshake_reach_target(self):
        seen = {}

        def record(conn):
            stream = conn.makefile("rb")
            seen["body"] = stream.read(5)
            portfwd.close_quietly(stream, conn)

        target = spawn(bound_server(), record)
        mux = bound_server()
        threading.Thread(target=portfwd.serve_multiplex, args=(mux,), daemon=True).start()
        conn = open_client(mux.getsockname()[1])
        conn.sendall(b"%d\n" % target)
        conn.sendall(b"body!")
        conn.shutdown(socket.SHUT_WR)
        conn.recv(4096)
        conn.close()
        self.assertEqual(seen["body"], b"body!")


class SidecarTest(unittest.TestCase):
    def test_sends_handshake_then_relays(self):
        seen = {}

        def fake_mux(conn):
            stream = conn.makefile("rb")
            seen["handshake"] = stream.readline()
            data = stream.read(5)
            conn.sendall(data)
            portfwd.close_quietly(stream, conn)

        mux_port = spawn(bound_server(), fake_mux)
        listener = bound_server()
        sidecar_port = listener.getsockname()[1]
        handler = lambda conn: portfwd.handle_sidecar_conn(conn, 3111, "127.0.0.1", mux_port)
        threading.Thread(target=portfwd.accept_loop, args=(listener, handler), daemon=True).start()

        conn = open_client(sidecar_port)
        conn.sendall(b"hello")
        self.assertEqual(conn.recv(4096), b"hello")
        self.assertEqual(seen["handshake"], b"3111\n")
        conn.close()

    def test_dead_mux_closes_client(self):
        dead = bound_server().getsockname()[1]
        listener = bound_server()
        handler = lambda conn: portfwd.handle_sidecar_conn(conn, 3111, "127.0.0.1", dead)
        threading.Thread(target=portfwd.accept_loop, args=(listener, handler), daemon=True).start()
        conn = open_client(listener.getsockname()[1])
        self.assertEqual(conn.recv(4096), b"")
        conn.close()


class MainTest(unittest.TestCase):
    def test_usage_without_args(self):
        self.assertEqual(portfwd.main(["pia-portfwd"]), 2)

    def test_unknown_role(self):
        self.assertEqual(portfwd.main(["pia-portfwd", "sideways", "1", "2"]), 2)


if __name__ == "__main__":
    unittest.main(verbosity=2)
