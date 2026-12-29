"""M4 Deploy v1.0.1 for receiver 2.5. Use --deploy to launch a CPR or --stage to upload only. Default is a RAM echo test."""
import argparse
import hashlib
import os
import re
import zlib
from pathlib import Path
import socket
import time

PORT = 49407

def read_exact(conn, size):
    data = bytearray()
    while len(data) < size:
        chunk = conn.recv(size - len(data))
        if not chunk:
            raise EOFError(f"Disconnected after {len(data)} of {size} bytes")
        data.extend(chunk)
    return bytes(data)

def verify(conn, data, split=False):
    conn.settimeout(15)
    conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
    if read_exact(conn, 4) != b"M4D1":
        raise ValueError("Unexpected peer greeting")
    start = time.monotonic()
    for pos in range(0, len(data), 128):
        block = data[pos:pos+128]
        packet = bytes([len(block)]) + block
        if split and pos == 0:
            conn.sendall(packet[:4])
            time.sleep(.05)
            conn.sendall(packet[4:])
        else:
            conn.sendall(packet)
        echoed = read_exact(conn, len(block))
        if echoed != block:
            bad = next(i for i, pair in enumerate(zip(block, echoed)) if pair[0] != pair[1])
            raise ValueError(f"Mismatch at byte {pos+bad}")
    conn.sendall(b"\0")
    if conn.recv(1):
        raise ValueError("Unexpected data after transfer")
    print(f"Verified {len(data)} bytes in {time.monotonic()-start:.2f}s. SHA-256 {hashlib.sha256(data).hexdigest()}")

def encode_name(name):
    if not name:
        return b""
    if (len(name)>96 or not re.fullmatch(r"[A-Za-z0-9_-](?:[A-Za-z0-9 _-]*[A-Za-z0-9_-])?\.[Cc][Pp][Rr]",name)
            or Path(name).stem.upper() in {"CON","PRN","AUX","NUL",*(f"{p}{n}" for p in ("COM","LPT") for n in range(1,10))}):
        raise ValueError("Use a CPR basename up to 96 ASCII characters with letters, numbers, spaces, hyphens and underscores")
    return name.encode("ascii")

def stage(conn, data, batch=4, *, name="", full=False, block=2048, fault=None, launch=False, replace=False):
    if launch and (not name or data[:4]!=b"RIFF" or data[8:12]!=b"AMS!" or int.from_bytes(data[4:8],"little")!=len(data)-8):
        raise ValueError("Deploy needs a named RIFF AMS! cartridge")
    if replace and not launch:
        raise ValueError("Replacement requires Deploy and the UPDATE loader")
    target = encode_name(name)
    expected = zlib.crc32(data)
    if not 1 <= len(data) <= 1048576:
        raise ValueError("Choose a file from 1 byte through 1 MiB")
    host, port = conn.getpeername()
    token = os.urandom(8)
    start = time.monotonic()
    stride = block
    read_stride = 128 * batch
    written = checked = retries = 0
    phase = 0
    step = "waiting for M4 Deploy 2.5"
    def progress(action, count):
        if count == len(data) or count % 16384 < stride:
            print(f"{action} {count:,}/{len(data):,} bytes  {time.monotonic()-start:.1f}s", flush=True)
    def configure(s):
        s.settimeout(120)
        s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
    def reconnect():
        nonlocal retries
        retries += 1
        print(f"Reconnect {retries} during {step}", flush=True)
        deadline = time.monotonic()+20
        while True:
            time.sleep(.15)
            try:
                return socket.create_connection((host, port+retries), timeout=1)
            except OSError:
                if time.monotonic() >= deadline:
                    raise
    try:
        configure(conn)
        if read_exact(conn,4) != (b"M4U8" if replace else b"M4L7" if launch else b"M4D7"):
            raise ValueError("Use UPDATE for Deploy -Replace, DEPLOY for Deploy, or STAGE for Stage")
        step = "creating M4NEXT5.TMP"
        conn.sendall(b"S"+token+bytes([len(target)])+target+block.to_bytes(2,"little")+len(data).to_bytes(4,"little"))
        status = conn.recv(1)
        if status == b"\x1c":
            conn.recv(1)
            raise FileExistsError("Inspect M4PREV5.BAK in the M4 folder before updating")
        if status == b"\x15":
            conn.recv(1)  # Let the CPC finish sending before closing.
            raise FileExistsError(f"{name} already exists in the M4 directory")
        if status == b"\x16":
            conn.recv(1)
            raise ValueError("Cannot confirm M4 directory listing")
        if status != b"\x06":
            raise FileExistsError("Cannot create M4NEXT5.TMP. Check for an existing file or SD error")
        phase = 1
        while True:
            try:
                while phase == 1 and written < len(data):
                    step = f"writing at offset {written:,}"
                    group = data[written:written+stride]
                    packet = group
                    time.sleep(.003)
                    if fault:
                        fault(conn,phase,written,packet)
                    conn.sendall(packet)
                    ack = read_exact(conn,1)
                    if ack == b"\x15":
                        try:
                            rc = read_exact(conn,1)[0]
                            conn.recv(1)
                        except (EOFError,OSError) as exc:
                            raise ValueError("SD write failed") from exc
                        raise ValueError(f"C_WRITE2 returned {rc:02X}")
                    if ack != b"\x06":
                        raise ValueError("Invalid write acknowledgement")
                    written += len(group)
                    progress("Written",written)
                if phase == 1:
                    step = "closing and reopening the SD file"
                    time.sleep(.003)
                    conn.sendall(b"\0")
                    size = int.from_bytes(read_exact(conn,4),"little")
                    if size != len(data):
                        raise ValueError(f"SD size {size}, expected {len(data)}")
                    print("File closed and reopened. Verifying...",flush=True)
                    phase = 2
                if not full:
                    step = "computing CPC CRC32"
                    conn.sendall(b"\xfe")
                    actual_crc = int.from_bytes(read_exact(conn,4),"little")
                    if actual_crc != expected:
                        conn.sendall(b"\xff")
                        conn.recv(1)
                        raise ValueError(f"CRC mismatch: CPC {actual_crc:08X}, PC {expected:08X}. Temporary file left in place")
                    print(f"CRC32 matched {expected:08X}", flush=True)
                    break
                while checked < len(data):
                    step = f"reading back at offset {checked:,}"
                    group = data[checked:checked+read_stride]
                    lengths = bytes(len(group[i:i+128]) for i in range(0,len(group),128))
                    packet = bytes([len(lengths)])+lengths
                    time.sleep(.003)
                    if fault:
                        fault(conn,phase,checked,packet)
                    conn.sendall(packet)
                    actual = read_exact(conn,len(group))
                    if actual != group:
                        conn.sendall(b"\xff")
                        conn.recv(1)
                        diff = next(i for i,v in enumerate(actual) if v != group[i])
                        raise ValueError(f"SD mismatch at byte {checked+diff:,}")
                    checked += len(group)
                    progress("Checked",checked)
                break
            except (EOFError, OSError):
                if phase==2 and not full:
                    checked = 0
                if retries >= 8:
                    raise
                conn.close()
                conn = reconnect()
                configure(conn)
                if read_exact(conn,4) != b"M4R7":
                    raise ValueError("Unexpected recovery greeting")
                conn.sendall(token+checked.to_bytes(4,"little"))
                reply = read_exact(conn,5)
                value = int.from_bytes(reply[1:],"little")
                if phase == 1 and reply[0]==1 and written <= value <= min(len(data), written+stride):
                    written = value
                    print(f"Resuming write at {written:,}",flush=True)
                elif reply[0]==2 and written==value==len(data):
                    phase = 2
                    print(f"Resuming readback at {checked:,}",flush=True)
                else:
                    raise ValueError("Inconsistent recovery state")
        step = "confirming close and filename"
        time.sleep(.003)
        conn.sendall(b"\0")
        final = read_exact(conn,1)
        errors = {
            0x17: "Could not publish. Inspect the M4 folder",
            0x18: "Replacement failed. The previous CPR was restored",
            0x19: "Recovery needed. Keep M4PREV5.BAK, M4NEXT5.TMP and any CPR",
            0x1a: "New CPR installed but M4PREV5.BAK could not be removed. Launch cancelled",
            0x1c: "Existing M4PREV5.BAK preserved. Launch cancelled",
        }
        if final[0] in errors:
            conn.recv(1)
            raise ValueError(errors[final[0]])
        if final in (b"\x15", b"\x16"):
            conn.recv(1)
            raise ValueError("Destination appeared during transfer" if final==b"\x15" else "Directory scan could not confirm temporary file")
        if final!=b"\x06" or conn.recv(1):
            raise ValueError("Missing final confirmation. Inspect the SD folder before retrying")
    except FileExistsError:
        raise
    except (OSError, EOFError, ValueError) as err:
        raise ValueError(f"{step} after {time.monotonic()-start:.1f}s: {err}") from err
    finally:
        conn.close()
    print(f"Verified {name or 'M4NEXT5.TMP'} ({len(data)} bytes) in {time.monotonic()-start:.1f}s, reconnects: {retries}. SHA-256 {hashlib.sha256(data).hexdigest()}")

def main():
    p = argparse.ArgumentParser(description=__doc__)
    mode = p.add_mutually_exclusive_group()
    mode.add_argument("--connect", metavar="CPC_IP", help="CPC listening address (default 127.0.0.1)")
    mode.add_argument("--listen", metavar="PC_IP", help="bind this PC address and wait for the CPC")
    p.add_argument("file", nargs="?", type=Path, help="optional non-sensitive file, otherwise use a test pattern")
    p.add_argument("--replace",action="store_true",help="allow verified replacement with the UPDATE loader")
    p.add_argument("--deploy",action="store_true",help="send a CPR to the locally armed DEPLOY loader for M4RUN")
    p.add_argument("--stage", action="store_true", help="create M4NEXT5.TMP and verify by rereading from SD")
    p.add_argument("--batch", type=int, choices=range(1,5), default=4)
    p.add_argument("--full",action="store_true",help="compare all returned bytes instead of CPC CRC32")
    p.add_argument("--block",type=int,choices=(128,256,512,1024,2048),default=2048)
    a = p.parse_args()
    if a.replace and not a.deploy:
        p.error("--replace requires --deploy")
    if a.deploy:
        if a.stage or not a.file or a.file.suffix.lower()!=".cpr":
            p.error("--deploy requires a .cpr and cannot be combined with --stage")
        a.stage = True
    name = a.file.name if a.stage and a.file and a.file.suffix.lower()==".cpr" else ""
    encode_name(name)
    if a.stage and a.listen:
        p.error("STAGE uses --connect")
    data = a.file.read_bytes() if a.file else bytes(range(256))*16 + b"M4!"
    if a.listen:
        with socket.socket() as listener:
            listener.bind((a.listen, PORT))
            listener.listen(1)
            listener.settimeout(45)
            print("Waiting on", listener.getsockname(), flush=True)
            conn, peer = listener.accept()
            print("Connected from", peer)
    else:
        conn = socket.create_connection((a.connect or "127.0.0.1", PORT), timeout=8)
    with conn:
        if a.stage:
            stage(conn, data, a.batch, name=name, full=a.full, block=a.block, launch=a.deploy, replace=a.replace)
            if a.deploy:
                print("Transfer verified. Check the Plus for the M4RUN launch result.")
        else:
            verify(conn, data)

if __name__ == "__main__":
    try:
        main()
    except (OSError, EOFError, ValueError) as exc:
        raise SystemExit(f"M4 Deploy failed: {exc}")
