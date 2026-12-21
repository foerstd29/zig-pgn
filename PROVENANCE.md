# Provenance

This is a private extraction of two modules from the OpenBook project. The starting files were copied byte-for-byte from `server/vendor/openbook-zig-lib` at commit `812864aedff98caecbca384eb05f6083c819a1c3`. These are the upstream blob IDs, not checksums of the current package:

| File | Git blob SHA-1 |
|---|---|
| `src/chess/root.zig` | `ff621f0faa97bdcf1cde0796594cc9dcb71e8f4e` |
| `src/pgn/root.zig` | `af31eb3dda711a64b188d45e29a2bfbc0b8c7aff` |

This package now filters ordinary legal moves without making and unmaking every candidate. The chess change and its regression tests were developed for this extraction; the PGN source remains unchanged.

OpenBook's source notes (L02) record that Water was evaluated as a Zig chess-library candidate and that no third-party code was copied into the chess core. The two copied source files contain no additional license notices. This does not constitute a complete ownership review.

This extraction includes no SQLite amalgamation, Stockfish code or binaries, opening databases, book text, or OpenBook application code. The stand-alone build and demonstration belong to this extraction. No license grant is made here; verify rights and select a license before publicly distributing the code.
