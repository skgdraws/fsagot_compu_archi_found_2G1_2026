#!/usr/bin/env python3
"""Convert byte-addressed RV32 instruction images between BIN and HEX."""

from __future__ import annotations

import argparse
from pathlib import Path
import sys


def read_hex(path: Path, max_bytes: int | None = None) -> bytes:
    """Read one hexadecimal byte per token, allowing comments and addresses."""
    if max_bytes is not None and max_bytes < 0:
        raise ValueError("max_bytes must be non-negative")
    data = bytearray()
    address = 0

    for line_number, raw_line in enumerate(path.read_text(encoding="ascii").splitlines(), 1):
        line = raw_line.split("#", 1)[0].split("//", 1)[0]
        for token in line.split():
            if token.startswith("@"):
                try:
                    address = int(token[1:], 16)
                except ValueError as error:
                    raise ValueError(f"{path}:{line_number}: invalid address {token!r}") from error
                if max_bytes is not None and address > max_bytes:
                    raise ValueError(
                        f"{path}:{line_number}: address exceeds {max_bytes} bytes"
                    )
                if address < len(data):
                    raise ValueError(f"{path}:{line_number}: address overlaps prior data")
                data.extend(b"\x00" * (address - len(data)))
                continue
            token = token.removeprefix("0x").removeprefix("0X")
            if len(token) != 2:
                raise ValueError(
                    f"{path}:{line_number}: expected one byte per token, got {token!r}"
                )
            try:
                value = int(token, 16)
            except ValueError as error:
                raise ValueError(f"{path}:{line_number}: invalid byte {token!r}") from error
            if max_bytes is not None and address >= max_bytes:
                raise ValueError(
                    f"{path}:{line_number}: image exceeds {max_bytes} bytes"
                )
            if address < len(data):
                data[address] = value
            else:
                data.append(value)
            address += 1
    return bytes(data)


def write_hex(path: Path, data: bytes) -> None:
    """Write one byte per line in the format consumed by rv32_memory."""
    path.write_text("".join(f"{byte:02x}\n" for byte in data), encoding="ascii")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("format", choices=("bin2hex", "hex2bin"))
    parser.add_argument("input", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()

    try:
        if args.format == "bin2hex":
            write_hex(args.output, args.input.read_bytes())
        else:
            args.output.write_bytes(read_hex(args.input))
    except (OSError, ValueError) as error:
        print(f"rv32_image: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
