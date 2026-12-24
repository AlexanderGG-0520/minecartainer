#!/usr/bin/env python3
"""Tiny deterministic Minecraft Status Ping fixture for readiness tests."""
import json
import socket
import struct
import sys
import time

mode = sys.argv[1]
port = int(sys.argv[2])
delay = float(sys.argv[3]) if len(sys.argv) > 3 else 0
port_file = sys.argv[4] if len(sys.argv) > 4 else None
host = sys.argv[5] if len(sys.argv) > 5 else "127.0.0.1"
family = socket.AF_INET6 if ":" in host else socket.AF_INET
server = socket.socket(family)
server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
server.bind((host, port))
server.listen(8)
if port_file:
    with open(port_file, "w", encoding="ascii") as output:
        output.write(str(server.getsockname()[1]))
time.sleep(delay)


def read_varint(conn):
    value = shift = 0
    while shift < 35:
        byte = conn.recv(1)
        if not byte:
            raise EOFError
        byte = byte[0]
        value |= (byte & 0x7F) << shift
        if byte < 0x80:
            return value
        shift += 7
    raise ValueError("bad varint")


while True:
    conn, _ = server.accept()
    with conn:
        if mode == "tcp-only" or mode == "stall":
            time.sleep(5)
            continue
        try:
            packet_size = read_varint(conn)
            handshake = conn.recv(packet_size)
            if not handshake:
                continue
            request_size = read_varint(conn)
            request = conn.recv(request_size)
            if not request or request[0] != 0:
                continue
            if mode == "bad-json":
                status = b'{"version":{"name":}}'
            else:
                status = json.dumps({"version": {"name": "fixture-日本語", "protocol": 763}}).encode()
            packet_id = b"\x01" if mode == "wrong-id" else b"\x00"
            response = packet_id + bytes([len(status)]) + status
            frame_length = len(response) + (8 if mode == "truncated" else 0)
            conn.sendall(bytes([frame_length]) + response)
        except (EOFError, OSError, ValueError):
            pass
