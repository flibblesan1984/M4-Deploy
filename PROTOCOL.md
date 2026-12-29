# Receiver 2.5 protocol

TCP streams use little-endian integers. Codes below are hexadecimal. Read exactly the stated length even if the network splits a message. Only use a trusted LAN. The session token associates reconnects with a transfer and provides no authentication.

## Upload

1. Connect to TCP 49407. The receiver sends four ASCII bytes, M4D7 for STAGE, M4L7 for DEPLOY or M4U8 for UPDATE. Require an exact match.
2. Send ASCII S, eight random session bytes, a one-byte name length, the ASCII CPR basename without a terminator, a two-byte block size and a four-byte file length. An empty name is for a STAGE diagnostic that stays in M4NEXT5.TMP. Expect 06 before writing. A destination conflict returns 15, a temporary file error 16 and a backup conflict 1C.
3. Send raw groups of 128, 256, 512, 1024 or 2048 bytes as negotiated. Shorten the last group to the declared file length. Wait for 06 per group. A write failure can return 15 and an M4 result byte. The 2048-byte default uses two SD writes of at most 1024 bytes each.
4. Send 00 to close and reopen. Compare the returned four-byte size with the input length. Send FE to request a four-byte IEEE CRC32 compatible with Python zlib.crc32. Full readback instead sends a one-byte count from 1 to 4 followed by that many one-byte lengths from 1 to 128. Read their combined byte count and repeat to EOF.
5. On a mismatch send FF and stop. On success send 00 to publish. Require 06 and a clean disconnect. Only a successful launch mode hands control back to BASIC for M4RUN.

## Reconnect

During streaming keep the receiver running. Retry on successive ports 49408 through 49415. Expect M4R7, then send the original token and four-byte verified readback offset. Receive a phase byte and four-byte write offset. Resume writes in phase 1 at the confirmed offset. Phase 2 requires the entire file written and resumes verification. Follow the offset checks in m4deploy.py. An ambiguous final acknowledgement requires manual inspection.

## Recovery

UPDATE checks the temporary file before renaming the previous CPR to M4PREV5.BAK. It renames the upload to the requested filename and checks the published size before removing the backup. A failed rename triggers a restore attempt. The pair of renames can be interrupted by power loss.

| Final code | Meaning |
| --- | --- |
| 15 / 16 | Destination conflict or temporary file check failed |
| 17 | Publication failed |
| 18 | Replacement failed and the old CPR was restored |
| 19 | Manual recovery required |
| 1A | Installed but backup removal failed, launch cancelled |
| 1C | Existing backup preserved |

After an interruption, copy the directory to your PC before making changes. M4PREV5.BAK is the previous cartridge. If the CPR is missing, restore that backup under the original name. If both exist, compare them against your known builds. M4NEXT5.TMP can be incomplete. Move leftover temporary and backup files out of the directory after recovery. Avoid concurrent SD edits during transfer.

## RAM diagnostics

WAITPC pairs with Connect and CALLPC pairs with Listen. The CPC sends M4D1. The PC sends a length byte and up to 128 bytes per request. The CPC echoes the payload. A zero length ends the session. These modes do not write files.
