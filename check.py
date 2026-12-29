from pathlib import Path
import shutil, socket, struct, subprocess, sys, tempfile, time
from m4deploy import verify, stage, PORT

root = Path(__file__).resolve().parent
if len(sys.argv)<2: raise SystemExit("Usage: python check.py EMULATOR_DIR [CPR DEPLOY|UPDATE M4RUN_ROM [--lowmem]]")
src = Path(sys.argv[1]).resolve()
sample = Path(sys.argv[2]).read_bytes() if len(sys.argv)>2 else bytes(range(256))*16 + b"M4!"
frames = 6200 if len(sample)>32768 else 1500
out = root/"results"
out.mkdir(exist_ok=True)
for name in (sys.argv[3:4] or ["ROLLBACK","BUSY","CORRUPT","STAGE","DROP","EXISTS","TARGET","BADCRC","CALLPC","WAITPC"]):
    basic = "STAGE" if name in ("DROP","EXISTS","TARGET","BADCRC") else name

    if name in ("ROLLBACK","BUSY","CORRUPT"):
        basic="UPDATE"
        body=bytes.fromhex("f376").ljust(16384,b"\0")
        trial=struct.pack("<4sI8sI",b"RIFF",len(body)+12,b"AMS!cb00",len(body))+body
    if name in ("DEPLOY","UPDATE"):
        frames = max(frames, 2000)
    with tempfile.TemporaryDirectory() as tmp, socket.socket() as sock:
        work = Path(tmp)
        shutil.copy2(src/"cpcse.exe", work)
        for dll in src.glob("*.dll"):
            shutil.copy2(dll,work)
        shutil.copytree(src/"roms", work/"roms")
        shutil.copyfile(src/"roms/ParaDOS 1-2+.ROM", work/"para.rom")
        shutil.copytree(root/"sd",work/"sd")
        (work/"cpcse.ini").write_text("romdir=roms\nm4net=1\nm4netlan=0\n")
        if name in ("DEPLOY","UPDATE"):
            shutil.copyfile(Path(sys.argv[4]) if len(sys.argv)>4 and sys.argv[4]!="--lowmem" else root/"M4RUN.ROM",work/"run.rom")
        target = work/"sd/M4NEXT5.TMP"
        previous = work/"sd/M4STAGE.TMP"
        previous.write_bytes(b"original")
        dest = work/"sd/Midnight-Run-GX.cpr"
        if name in ("DEPLOY","UPDATE"): dest=work/"sd"/Path(sys.argv[2]).name
        bak = work/"sd/M4PREV5.BAK"
        if basic=="UPDATE":
            dest.write_bytes(b"previous cartridge")
        if name=="BUSY":
            bak.write_bytes(b"other backup")
        if name=="UPDATE" and dest.name.lower()=="counter.cpr":
            (work/"sd/saves").mkdir(exist_ok=True)
            (work/"sd/saves/counter.SAV").write_bytes(b"CNT1\x01"+bytes(122)+b"\xfe"+bytes(16256))
        save = dest.with_suffix(".sav")
        if name not in ("DEPLOY","UPDATE"): save.write_bytes(b"save")
        similar = dest.with_suffix(".cpr.bak")
        similar.write_bytes(b"backup")
        if name=="TARGET":
            (dest.parent/dest.name.upper()).write_bytes(b"prior")
        if name=="EXISTS":
            target.write_bytes(b"previous file")
        sock.bind(("127.0.0.1",0))
        port = sock.getsockname()[1]
        f = work/"sd/M4TEST.BIN"
        data = bytearray(f.read_bytes())
        assert struct.unpack_from("<H",data,136)[0]==PORT
        struct.pack_into("<H",data,136,port)
        if name=="ROLLBACK":
            # Break only the install rename source in this temporary receiver.
            marker=b"\x0f\x43M4NEXT5.TMP"
            assert data.count(marker)==1
            data[data.index(marker)+2]=ord("X")
        f.write_bytes(data)
        if name=="CALLPC":
            sock.listen(1)
            sock.settimeout(15)
        else:
            sock.close()
        keys = "r230,KeyR,KeyU,KeyN,ShiftLeft+Digit2,"+",".join("Key"+c for c in basic)+",Enter,r100"
        # Reproduce the BASIC memory ceiling left by BENCH and STAGE.
        if name in ("DEPLOY","UPDATE") and "--lowmem" in sys.argv:
            keys = keys.replace("r230,", "r230,KeyM,KeyE,KeyM,KeyO,KeyR,KeyY,Space,Digit1,Digit6,Digit3,Digit8,Digit3,Enter,r40,")
        if name=="CALLPC":
            keys += ",Digit1,Digit2,Digit7,Period,Digit0,Period,Digit0,Period,Digit1,Enter" if len(sys.argv)>2 else ",Enter"
        print(name, port, flush=True)
        with subprocess.Popen([str(work/"cpcse.exe"),"--model","cpc6128plus","--m4","sd",
                "--xrom","7=para.rom",*(["--xrom","4=run.rom"] if name in ("DEPLOY","UPDATE") else []),"--shot","out.bmp","--savesna","out.sna",
                "--frames",str(frames),"--keys",keys+",r"+str(frames-360)],cwd=work,creationflags=getattr(subprocess,"CREATE_NO_WINDOW",0)) as proc:
            try:
                if name=="CALLPC":
                    conn,_=sock.accept()
                else:
                    deadline=time.monotonic()+25
                    while True:
                        try:
                            conn=socket.create_connection(("127.0.0.1",port),.4)
                            break
                        except OSError:
                            if proc.poll() is not None or time.monotonic()>deadline:
                                raise
                with conn:
                    if name in ("ROLLBACK","BUSY","CORRUPT"):
                        import m4deploy, contextlib
                        from unittest.mock import patch
                        try:
                            with (patch.object(m4deploy.zlib,"crc32",return_value=1) if name=="CORRUPT" else contextlib.nullcontext()):
                                stage(conn,trial,name=dest.name,launch=True,replace=True)
                        except (ValueError,FileExistsError) as e:
                            print(e,flush=True)
                            assert {"ROLLBACK":"was restored","BUSY":"M4PREV5.BAK","CORRUPT":"CRC mismatch"}[name] in str(e)
                        else:
                            raise AssertionError("Update should have stopped")
                    elif name in ("EXISTS","TARGET"):
                        try:
                            stage(conn, sample, name=dest.name)
                        except FileExistsError:
                            print("Existing file refused")
                        else:
                            raise AssertionError("Expected refusal")
                    elif name=="DROP":
                        pending = {1,2}
                        def interrupt(sock, phase, offset, packet):
                            if phase not in pending or offset < (418816 if len(sample)>420000 else 512):
                                return
                            pending.remove(phase)
                            if phase==1:
                                sock.sendall(packet[:195])
                                time.sleep(.08)
                            else:
                                sock.sendall(packet)
                                sock.recv(32)
                            sock.close()
                            raise EOFError("deliberate drop")
                        stage(conn, sample, name=dest.name, full=True, fault=interrupt)
                        assert not pending
                    elif name=="BADCRC":
                        import m4deploy
                        from unittest.mock import patch
                        with patch.object(m4deploy.zlib,"crc32",return_value=1):
                            try:
                                stage(conn,sample,name=dest.name)
                            except ValueError as e:
                                assert "CRC mismatch" in str(e)
                            else:
                                raise AssertionError("CRC mismatch accepted")
                    elif name in ("DEPLOY","UPDATE"):
                        stage(conn,sample,name=dest.name,launch=True,replace=name=="UPDATE")
                    elif name=="STAGE":
                        stage(conn, sample, name=dest.name)
                    else:
                        verify(conn, sample, split=True)
            finally:
                try:
                    proc.wait(timeout=100)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    raise
                if (work/"out.bmp").exists():
                    shutil.copyfile(work/"out.bmp",out/(name+".bmp"))
            assert proc.returncode==0
            assert previous.read_bytes()==b'original'
            if name not in ("DEPLOY","UPDATE"):
                assert (work/"out.sna").read_bytes()[256+0x400a]==({"ROLLBACK":4,"BUSY":4,"CORRUPT":2,"EXISTS":4,"TARGET":4,"BADCRC":2}.get(name,1)), "Unexpected CPC result"
            if name=="BUSY":
                assert bak.read_bytes()==b"other backup"
            else:
                assert not bak.exists()
            assert similar.read_bytes()==b"backup"
            if name in ("DEPLOY","UPDATE"):
                assert dest.read_bytes()==sample
                print([str(f.relative_to(work)) for f in (work/"sd").rglob("*")])
                if dest.name.lower()=="counter.cpr":
                    assert (work/"sd/saves/counter.SAV").read_bytes()[:5]==(b"CNT1\x02" if name=="UPDATE" else b"CNT1\x01")
                elif dest.name.lower()=="midnight-run-gx.cpr":
                    assert (work/"sd/saves/Midnight-Run-GX.SAV").stat().st_size==16384
                    assert (work/"out.sna").read_bytes()[256+0x4000:256+0x4010] != data[128:144]
                continue
            assert save.read_bytes()==b"save"
            if basic=="UPDATE":
                assert dest.read_bytes()==b"previous cartridge"
                if name=="BUSY": assert not target.exists()
                else: assert target.read_bytes()==trial
            elif name in ("STAGE","DROP"):
                assert dest.read_bytes()==sample and not target.exists()
            elif name=="TARGET":
                assert (dest.parent/dest.name.upper()).read_bytes()==b"prior" and not target.exists()
            elif name in ("EXISTS","BADCRC"):
                assert target.read_bytes()==(b"previous file" if name=="EXISTS" else sample) and not dest.exists()
            else:
                assert not target.exists() and not dest.exists()
