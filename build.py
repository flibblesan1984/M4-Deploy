import struct
import subprocess
from pathlib import Path

root = Path(__file__).resolve().parent
out = root/"sd"
out.mkdir(exist_ok=True)
# Four aligned byte planes for the reflected IEEE CRC32 update.
table = bytearray(1024)
for index in range(256):
    crc = index
    for _ in range(8):
        crc = (crc >> 1) ^ (0xEDB88320 if crc & 1 else 0)
    for plane in range(4):
        table[plane*256+index] = (crc >> (8*plane)) & 255
(root/"crc.bin").write_bytes(table)
subprocess.run(["rasm", "probe.asm", "-ob", "probe.bin"], cwd=root, check=True)
data = (root/"probe.bin").read_bytes()
header = bytearray(128)
header[1:12] = b"M4TEST  BIN"
header[18] = 2
struct.pack_into("<HHBHH", header, 19, 0, 0x4000, 255, len(data), 0x4000)
header[64:67] = len(data).to_bytes(3, "little")
struct.pack_into("<H", header, 67, sum(header[:67]))
(out/"M4TEST.BIN").write_bytes(header + data)
for name, mode in [("WAITPC",0), ("CALLPC",1), ("STAGE",2), ("DEPLOY",3), ("UPDATE",4)]:
    lines = ['10 MEMORY &3FFF:LOAD"M4TEST.BIN",&4000', f'20 POKE &4003,{mode}']
    if mode == 1:
        lines += ['30 PRINT "Press ENTER for localhost or type the PC"', '40 PRINT "IP with dots, e.g. 192.168.1.10"',
                  '50 LINE INPUT "PC IP ";a$:IF a$="" THEN 100',
                  '60 a$=a$+".":i=7',
                  '65 j=INSTR(a$,"."):IF j<2 THEN 50',
                  '70 v=VAL(LEFT$(a$,j-1)):IF v<0 OR v>255 THEN 50',
                  '80 POKE &4000+i,v:a$=MID$(a$,j+1):i=i-1:IF i>=4 THEN 65', '90 IF a$<>"" THEN 50', '95 GOTO 110', '100 POKE &4007,127:POKE &4006,0:POKE &4005,0:POKE &4004,1']
    lines += ['110 CALL &4000']
    if mode>=3:
        # BENCH and older loaders leave HIMEM at &3FFF across RUNs.
        # The transfer image already occupies &4000..&60FF and beyond. Release that
        # workspace before M4RUN, while preserving a normal higher HIMEM.
        lines[0]='10 h!=HIMEM:IF h!=&3FFF THEN h!=&6000'
        lines.insert(1,'15 MEMORY &3FFF:LOAD"M4TEST.BIN",&4000')
        lines += ['120 IF PEEK(&400A)<>1 THEN MEMORY h!:END',
                  '130 n=PEEK(&400B):IF n<5 OR n>96 THEN MEMORY h!:END',
                  '140 f$="":FOR i=1 TO n:f$=f$+CHR$(PEEK(&400B+i)):NEXT',
                  '150 MEMORY h!',
                  '160 PRINT "Launching ";f$:|M4RUN,@f$']
    (out/(name+".BAS")).write_bytes(("\r\n".join(lines)+"\r\n").encode())
