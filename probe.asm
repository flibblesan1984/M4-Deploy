org #4000
    jp start
modeFlag: db 0       ; 0 listen, 1 connect
hostIP: db 1,0,0,127 ; M4 stores the last octet first
portNum: dw 49407
result: db 0         ; 1 complete, 2 error, 3 cancelled

launchLen: db 0     ; &400B, only set once published
launchName: ds 96
start:
    push ix
    push iy
    ld (stackPtr),sp
    xor a
    ld (fileClose+3),a
    ld (fd),a
    ld (result),a
    ld (launchLen),a
    ld (phase),a
    ld (retries),a
    ld (blocks),a
    ld (blocks+1),a
    ld (state),a
    ld (lastCmd),a
    ld (reply+3),a
    ld hl,titleText
    call puts
    ld hl,sdName
    call #bcd4
    jp nc,failed
    ld a,c
    ld (slot),a
openSocket:
    ld hl,createPkt
    call request
    cp 1
    jp c,failed
    cp 5
    jp nc,failed
    ld (fd),a
    ld (endpoint+3),a
    ld (listenPkt+3),a
    ld (acceptPkt+3),a
    ld (sendPkt+3),a
    ld (recvPkt+3),a
    ld hl,(portNum)
    ld a,(retries)
    ld e,a
    ld d,0
    add hl,de
    ld (endpoint+8),hl
    ld hl,endpoint+4
    ld b,4
clearIP:
    ld (hl),0
    inc hl
    djnz clearIP
    ld a,(modeFlag)
    or a
    cp 1
    jr z,dial
    ld a,#38
    ld (endpoint+1),a
    ld hl,endpoint
    call request
    jp nz,failed
    ld hl,listenPkt
    call request
    jp nz,failed
    ld hl,acceptPkt
    call request
    jp nz,failed
    ld hl,waitingText
    jr waiting
dial:
    ld a,#32
    ld (endpoint+1),a
    ld hl,hostIP
    ld de,endpoint+4
    ld bc,4
    ldir
    ld hl,endpoint
    call request
    cp 2
    jp nc,failed
    ld hl,dialText
waiting:
    call puts
    call idle
    ld a,(phase)
    or a
    jp nz,resumeFile
    ld hl,connectedText
    call puts
    ld a,(modeFlag)
    cp 2
    jp nc,stageFile
    ld hl,hello
    ld de,payload
    ld bc,4
    ldir
    ld a,4
    call sendBlock
nextFrame:
    ld a,1
    call receiveExact
    ld a,(payload)
    or a
    jp z,done
    cp 129
    jp nc,failed
    push af
    call receiveExact
    pop af
    call sendBlock
    jr nextFrame
done:
    ld a,1
    ld hl,goodText
    jp finish
timedOut:
    ld hl,timeoutText
    jr showFailure
failed:
    ld hl,errorText
showFailure:
    call puts
    ld a,(lastCmd)
    call hexByte
    ld a,(reply+3)
    call hexByte
    ld a,(state)
    call hexByte
    ld a,(blocks+1)
    call hexByte
    ld a,(blocks)
    call hexByte
    ld a,2
    ld hl,newLine
    jr finish
cancelled:
    ld a,3
    ld hl,cancelText
finish:
    ld sp,(stackPtr)
    ld (result),a
    push hl
    call closeFile
    ld a,(fd)
    or a
    jr z,closed
    ld hl,closePkt
    call request
closed:
    pop hl
    call puts
    pop iy
    pop ix
    ret

; STAGE is a separate, explicit mode. The peer never selects a filename.
stageFile:
    ld hl,stageHello
    ld a,(modeFlag)
    cp 4
    jr nz,notUpdate
    ld hl,updateHello
    jr greet
notUpdate:
    cp 3
    jr nz,greet
    ld hl,launchHello
greet:
    ld de,payload
    ld bc,4
    ldir
    ld a,4
    call sendBlock
    ld a,1
    call receiveExact
    ld a,(payload)
    cp #53
    jp nz,failed
    ld a,8
    call receiveExact
    ld hl,payload
    ld de,sessionID
    ld bc,8
    ldir
    call getName
    ld a,(modeFlag)
    cp 3
    jr c,metadata
    ld a,(nameLen)
    or a
    jp z,failed
metadata:
    ; Negotiate write stride once, so even the largest packet fits 2048 bytes.
    ld a,6
    call receiveExact
    ld hl,(payload)
    ld a,h
    or l
    jp z,failed
    ld (stride),hl
    ld de,2049
    or a
    sbc hl,de
    jp nc,failed
    ld hl,(payload+2)
    ld (total),hl
    ld de,(payload+4)
    ld (total+2),de
    ld a,d
    or a
    jp nz,failed
    ld a,e
    cp 16
    jr c,validTotal
    jp nz,failed
    ld a,h
    or l
    jp nz,failed
validTotal:
    ld a,h
    or l
    or e
    jp z,failed
    ld a,#86 ; FatFs real mode, write, create new only
    call openFile
    jp nz,refused
    xor a
    ld (blocks),a
    ld (blocks+1),a
    ld hl,0
    ld (written),hl
    ld (written+2),hl
    ld a,1
    ld (phase),a
    call ackBlock
stride: dw 0
total: dw 0,0
groupSize: dw 0
writeLoop:
    ld hl,(total)
    ld de,(written)
    or a
    sbc hl,de
    ld de,(written+2)
    ld a,(total+2)
    sbc e
    jp c,failed
    ld de,(stride)
    jr nz,groupReady
    ld a,h
    or l
    jr nz,lastGroup
    ld a,1
    call receiveExact
    ld a,(payload)
    or a
    jp nz,failed
    jp reopen
lastGroup:
    push hl
    or a
    sbc hl,de
    pop hl
    jr nc,groupReady
    ex de,hl
groupReady:
    ld (groupSize),de
    ld hl,fileWrite+6
    call receiveWide
    ld hl,(groupSize)
    ld de,1024
    or a
    sbc hl,de
    jr c,singleWrite
    jr z,singleWrite
    ld (fileWrite+4),de
    ld hl,fileWrite
    call request
    jp nz,sdError
    ld hl,(groupSize)
    ld de,1024
    or a
    sbc hl,de
    ld (fileWrite+4),hl
    ld b,h
    ld c,l
    ld hl,fileWrite+6+1024
    ld de,fileWrite+6
    ldir
    jr lastWrite
singleWrite:
    ld hl,(groupSize)
    ld (fileWrite+4),hl
lastWrite:
    ld hl,fileWrite
    call request
    jp nz,sdError
    ; Count only completed writes. Never replay a committed block.
    ld hl,(blocks)
    inc hl
    ld (blocks),hl
    ld de,(groupSize)
    ld hl,(written)
    add hl,de
    ld (written),hl
    jr nc,noCarry
    ld hl,written+2
    inc (hl)
noCarry:
    call ackBlock
    jp writeLoop
sdError:
    ld (payload+1),a
    ld a,#15
    ld (payload),a
    xor a
    ld (phase),a
    ld a,2
    call sendBlock
    ld a,#1b
    ld (lastCmd),a
    ld a,(payload+1)
    ld (reply+3),a
    jp failed
reopen:
    call closeFile
    jp nz,failed
    ld a,#81
    call openFile
    jp nz,failed
    call handleSize
    ld hl,reply+3
    ld de,payload
    ld bc,4
    ldir
    ld a,2
    ld (phase),a
    ld a,4
    call sendBlock
readLoop:
    ld a,1
    call receiveExact
    ld a,(payload)
    cp #fe
    jp z,crcScan
    cp #ff
    jp z,mismatch
    cp 5
    jp nc,failed
    ld (batch),a
    or a
    jr z,readDone
readOne:
    ld a,1
    call receiveExact
    ld a,(payload)
    or a
    jp z,failed
    cp 129
    jp nc,failed
    ld (fileRead+4),a
    xor a
    ld (fileRead+5),a
    ld hl,fileRead
    call request
    jp nz,failed
    ld a,(fileRead+4)
    ld c,a
    ld b,0
    ld hl,reply+4
    ld de,payload
    ldir
    call sendBlock
    ld hl,batch
    dec (hl)
    jr nz,readOne
    jr readLoop
readDone:
    xor a
    ld (phase),a
    call closeFile
    jp nz,failed
    call publish
    ld a,(nameLen)
    ld (launchLen),a
    ld hl,destOpen+4
    ld de,launchName
    ld bc,96
    ldir
    call ackBlock
    jp done
refused:
    ld hl,refusedText
    ld a,4
    jp finish
mismatch:
    ld a,2
    ld hl,mismatchText
    jp finish
mismatchText: db "Verify failed. TMP kept.",13,10,0
ackBlock:
    ld a,#06
    ld (payload),a
    ld a,1
    jp sendBlock
openFile:
    ld (fileOpen+3),a
    ld hl,fileOpen
handleOpen:
    call request
    ld a,(reply+4)
    or a
    ret nz
    ld a,(reply+3)
    ld (fileClose+3),a
    ld (sizePkt+3),a
    ld (fileWrite+3),a
    ld (fileRead+3),a
    ld (seekPkt+3),a
    xor a
    ret
closeFile:
    ld a,(fileClose+3)
    or a
    ret z
    ld hl,fileClose
    call request
    ld a,0
    ld (fileClose+3),a
    ret
updateHello: db "M4U8"
launchHello: db "M4L7"
stageHello: db "M4D7"
phase: db 0       ; 1 write, 2 verify. Only active while file is open.
retries: db 0
written: dw 0,0
sessionID: ds 8
seekPkt: db 7,5,#43,0,0,0,0,0
resumeText: db "Socket error. Reconnecting...",13,10,0
resumeHello: db "M4R7"
netFault:
    ld a,(phase)
    or a
    jp z,failed
    ld a,(retries)
    cp 8
    jp nc,failed
    inc a
    ld (retries),a
    ld sp,(stackPtr)
    ld hl,closePkt
    call request
    xor a
    ld (fd),a
    ld hl,resumeText
    call puts
    call #bd19
    jp openSocket

; Only resume the file created in this run. A dropped connection
; cannot supply a new filename or alter the write position.
resumeFile:
    ld hl,resumeHello
    ld de,payload
    ld bc,4
    ldir
    ld a,4
    call sendBlock
    ld a,12
    call receiveExact
    ld hl,payload
    ld de,sessionID
    ld b,8
checkID:
    ld a,(de)
    cp (hl)
    jp nz,failed
    inc hl
    inc de
    djnz checkID
    ld a,(phase)
    cp 2
    jr nz,reportPosition
    ; Verification restarts at the last byte checked by the PC.
    ld hl,(written)
    ld de,(payload+8)
    or a
    sbc hl,de
    ld hl,(written+2)
    ld de,(payload+10)
    sbc hl,de
    jp c,failed
    ld hl,payload+8
    ld de,seekPkt+4
    ld bc,4
    ldir
    ld hl,seekPkt
    call request
    jp nz,failed
reportPosition:
    ld a,(phase)
    ld (payload),a
    ld hl,written
    ld de,payload+1
    ld bc,4
    ldir
    ld a,5
    call sendBlock
    ld a,(phase)
    cp 2
    jp z,readLoop
    jp writeLoop
refusedText: db "Cannot create M4NEXT5.TMP. File exists",13,10,"or SD unavailable.",13,10,0
fileOpen: db 15,1,#43,0,"M4NEXT5.TMP",0
sizePkt: db 3,#11,#43,0
handleSize:
    ld hl,sizePkt
    call request
    ld a,(reply)
    cp 6
    jp nz,failed
    ret
fileClose: db 3,4,#43,0
fileRead: db 5,2,#43,0,0,0
fileWrite: db 0,#1b,#43,0,0,0
    ds 2048
blocks: dw 0

; Never assume a TCP receive corresponds to a complete frame.
receiveExact:
    ld e,a
    ld d,0
    ld hl,payload
receiveWide:
    ld (recvPkt+4),de
    ld (cursorPtr),hl
    call resetTimer
moreData:
    call pollSocket
    jr nz,waitData
    ld hl,(state+2)
    ld a,h
    or l
    jr z,waitData
    ld hl,recvPkt
    call request
    jp nz,netFault
    ld bc,(reply+4)
    ld a,b
    or c
    jr z,waitData
    ld hl,(recvPkt+4)
    or a
    sbc hl,bc
    jp c,failed
    ld (recvPkt+4),hl
    ld hl,reply+6
    ld de,(cursorPtr)
    ldir
    ld (cursorPtr),de
    ld hl,(recvPkt+4)
    ld a,h
    or l
    ret z
    jr moreData
waitData:
    call waitFrame
    jr moreData
sendBlock:
    ld (sendPkt+4),a
    add 5
    ld (sendPkt),a
    ld hl,sendPkt
    call request
    jr z,idle
    cp 2
    jp nz,netFault
idle:
    call resetTimer
busyLoop:
    call pollSocket
    ret z
    call waitFrame
    jr busyLoop
resetTimer:
    ld hl,1500
    ld (timer),hl
    ld a,6
    ld (fastPoll),a
    ret
fastPoll: db 0
waitFrame:
    ld a,(fastPoll)
    or a
    jr z,sleepFrame
    dec a
    ld (fastPoll),a
    ret
sleepFrame:
    call #bd19
    ld hl,(timer)
    dec hl
    ld (timer),hl
    ld a,h
    or l
    jp z,timedOut
    ret
pollSocket:
    ld a,66
    call #bb1e
    jp nz,cancelled
    call mapBoard
    push bc
    ld hl,(#ff06)
    ld a,(fd)
    rlca
    rlca
    rlca
    rlca
    ld e,a
    ld d,0
    add hl,de
    ld de,state
    ld bc,4
    ldir
    pop bc
    call #b918
    ld a,(state)
    cp 3
    jp z,netFault
    cp 5
    jp nc,netFault
    or a
    ret

; Map the M4 ROM just for the command and response copy.
mapBoard:
    ld a,(slot)
    ld c,a
    jp #b90f
request:
    inc hl
    ld a,(hl)
    ld (lastCmd),a
    dec hl
    push hl
    call mapBoard
    pop hl
    push bc
    ld bc,#fe00
    ld a,(lastCmd)
    cp #1b
    jr nz,smallPacket
    ld de,(fileWrite+4)
    inc de
    inc de
    inc de
    inc de
    inc de
    inc de
largePacket:
    inc b
    outi
    dec de
    ld a,d
    or e
    jr nz,largePacket
    jr kick
smallPacket:
    ld a,(hl)
    inc a
packetLoop:
    inc b
    outi
    dec a
    jr nz,packetLoop
kick:
    ld bc,#fc00
    out (c),c
    ld hl,(#ff02)
    ld de,reply
    ld bc,128
    ld a,(lastCmd)
    cp 6
    jr z,copyReply
    ld bc,10
    cp #35
    jr nz,maybeRead
    ld bc,(recvPkt+4)
    jr addHeader
maybeRead:
    cp 2
    jr nz,copyReply
    ld bc,(fileRead+4)
addHeader:
    inc bc
    inc bc
    inc bc
    inc bc
    inc bc
    inc bc
copyReply:
    ldir
    pop bc
    call #b918
    ld a,(reply+3)
    or a
    ret
puts:
    ld a,(hl)
    or a
    ret z
    inc hl
    push hl
    call #bb5a
    pop hl
    jr puts

titleText: db 13,10,"M4 Deploy 2.5 TCP  /  ESC cancels",13,10,0
waitingText: db "Listening for PC...",13,10,0
dialText: db "Connecting to PC...",13,10,0
connectedText: db "Connected. Checking transfer...",13,10,0
goodText: db "PC confirmed transfer.",13,10,0
errorText: db "Error CMD RC NET BLOCK (hex)",13,10,0
timeoutText: db "Timeout CMD RC NET BLOCK (hex)",13,10,0
newLine: db 13,10,0
lastCmd: db 0
batch: db 0
hexByte:
    push af
    rrca
    rrca
    rrca
    rrca
    call digit
    pop af
    call digit
    ld a,32
    jp #bb5a
digit:
    and 15
    add 48
    cp 58
    jr c,printDigit
    add 7
printDigit:
    jp #bb5a
cancelText: db "Cancelled.",13,10,0
hello: db "M4D1"
sdName: db "S","D"+128
slot: db 0
stackPtr: dw 0
timer: dw 0
cursorPtr: dw 0
createPkt: db 5,#31,#43,0,0,6
endpoint: db 9,#38,#43,0,0,0,0,0,0,0
listenPkt: db 3,#39,#43,0
acceptPkt: db 3,#3a,#43,0
closePkt: db 3,#33,#43
fd: db 0
recvPkt: db 5,#35,#43,0,0,0
sendPkt: db 0,#34,#43,0,0,0
payload: ds 128
state: ds 4
reply: ds 2054
; Scan the reopened file locally in 1 KiB chunks. DE:BC holds the
; running CRC, low byte in C. Use IX as the data pointer.
crcScan:
    ld hl,checkingText
    call puts
    ld hl,(written)
    ld (remain),hl
    ld hl,(written+2)
    ld (remain+2),hl
    ld hl,#ffff
    ld (crcVal),hl
    ld (crcVal+2),hl
crcNext:
    ld a,66
    call #bb1e
    jp nz,cancelled
    ld hl,(remain+2)
    ld a,h
    or l
    jr nz,wholeChunk
    ld hl,(remain)
    ld a,h
    or l
    jp z,crcDone
    ld a,h
    cp 4
    jr c,haveChunk
wholeChunk:
    ld hl,1024
haveChunk:
    ld (fileRead+4),hl
    ex de,hl
    ld hl,(remain)
    or a
    sbc hl,de
    ld (remain),hl
    jr nc,crcRead
    ld hl,remain+2
    dec (hl)
crcRead:
    ld hl,fileRead
    call request
    jp nz,failed
    ; Fast path for full pages. Alternate registers hold the source
    ; and loop counter. Restore them before interrupts every eight bytes.
    ld hl,(fileRead+4)
    ld a,l
    or a
    jp nz,shortCRC
    ld a,h
    cp 4
    jp nz,shortCRC
    ld hl,reply+4
    ld b,128
fastCRC:
    di
    exx
    push bc
    push de
    push hl
    ld bc,(crcVal)
    ld de,(crcVal+2)
    repeat 8
    exx
    ld a,(hl)
    inc hl
    exx
    xor c
    ld l,a
    ld h,crcTable/256
    ld a,(hl)
    xor b
    ld c,a
    inc h
    ld a,(hl)
    xor e
    ld b,a
    inc h
    ld a,(hl)
    xor d
    ld e,a
    inc h
    ld d,(hl)
    rend
    ld (crcVal),bc
    ld (crcVal+2),de
    pop hl
    pop de
    pop bc
    exx
    ei
    dec b
    jp nz,fastCRC
    jp crcNext
shortCRC:
    ld ix,reply+4
    ld iy,(fileRead+4)
    ld bc,(crcVal)
    ld de,(crcVal+2)
crcByte:
    ld a,(ix+0)
    inc ix
    xor c
    ld l,a
    ld h,crcTable/256
    ld a,(hl)
    xor b
    ld c,a
    inc h
    ld a,(hl)
    xor e
    ld b,a
    inc h
    ld a,(hl)
    xor d
    ld e,a
    inc h
    ld d,(hl)
    dec iy
    ld a,iyh
    or iyl
    jr nz,crcByte
    ld (crcVal),bc
    ld (crcVal+2),de
    jp crcNext
crcDone:
    ld hl,crcVal
    ld de,payload
    ld b,4
crcInvert:
    ld a,(hl)
    cpl
    ld (de),a
    inc hl
    inc de
    djnz crcInvert
    ld a,4
    call sendBlock
    jp readLoop
remain: dw 0,0
crcVal: dw 0,0
checkingText: db "Checking SD file CRC32...",13,10,0

; Accept only a local CPR basename, never a supplied path or SAV.
; A zero length retains the fixed diagnostic TMP name.
getName:
    ld a,1
    call receiveExact
    ld a,(payload)
    ld (nameLen),a
    or a
    ret z
    cp 5
    jp c,failed
    cp 97
    jp nc,failed
    call receiveExact
    ld a,(nameLen)
    sub 4
    ld b,a
    ld hl,payload
    ld a,(hl)
    cp 32
    jp z,failed
nameLoop:
    ld a,(hl)
    cp 32
    jr z,nameOK
    cp 45
    jr z,nameOK
    cp 95
    jr z,nameOK
    cp 48
    jp c,failed
    cp 58
    jr c,nameOK
    and #df
    cp 65
    jp c,failed
    cp 91
    jp nc,failed
nameOK:
    inc hl
    djnz nameLoop
    dec hl
    ld a,(hl)
    cp 32
    jp z,failed
    inc hl
    ld a,(hl)
    cp 46
    jp nz,failed
    ld de,suffix
    ld b,3
checkSuffix:
    inc hl
    ld a,(hl)
    and #df
    ld c,a
    ld a,(de)
    cp c
    jp nz,failed
    inc de
    djnz checkSuffix
    inc hl
    ld (hl),0
    ld a,(nameLen)
    add 4
    ld (destOpen),a
    add 11
    ld (renamePkt),a
    ld a,(nameLen)
    inc a
    ld c,a
    ld b,0
    push bc
    ld hl,payload
    ld de,renamePkt+15
    ldir
    pop bc
    ld hl,payload
    ld de,destOpen+4
    ldir
    call scanNames
    and 2
    ld (wasPresent),a
    ret
; M4 2.0.8 can report stale FSTAT results. Follow Navigator's LS
; sequence and exhaust READDIR before any other SD command.
scanNames:
    xor a
    ld (seen),a
    ld hl,dirStart
    call request
scanNext:
    ld hl,dirNext
    call request
    ld a,(reply)
    cp 2
    jr z,scanDone
    jp c,scanError
    ld hl,seen
    set 0,(hl)
    ld de,destOpen+4
    call matches
    jr nz,scanTemp
    ld a,(reply+3)
    cp ">"
    jp z,nameConflict
    ld hl,seen
    set 1,(hl)
scanTemp:
    ld de,backupName
    call matches
    jr nz,nextTemp
    ld hl,seen
    set 3,(hl)
nextTemp:
    ld de,fileOpen+4
    call matches
    jr nz,scanNext
    ld hl,seen
    set 2,(hl)
    jr scanNext
scanDone:
    ld a,(seen)
    bit 0,a
    jp z,scanError
    ld a,(modeFlag)
    cp 4
    ld a,(seen)
    jr z,updateScan
    bit 1,a
    jp nz,nameConflict
    ret
updateScan:
    bit 3,a
    jp nz,backupBusy
    ret
matches:
    ld hl,reply+3
    ld a,(hl)
    cp ">"
    jr nz,compareName
    inc hl
compareName:
    ld a,(de)
    call uppercase
    ld b,a
    ld a,(hl)
    call uppercase
    cp b
    ret nz
    or a
    ret z
    inc hl
    inc de
    jr compareName
uppercase:
    cp "a"
    ret c
    cp "z"+1
    ret nc
    sub 32
    ret
dirStart: db 3,#25,#43,0
dirNext: db 3,6,#43,120
seen: db 0
; Reserve the old cartridge only after successful transfer verification.
; Never erase a backup found at entry. FatFs rename refuses collisions.
publish:
    ld a,(nameLen)
    or a
    ret z
    call scanNames
    bit 2,a
    jp z,scanError
    and 2
    ld b,a
    ld a,(wasPresent)
    cp b
    jp nz,scanError
    or a
    jr z,installNew
    ld hl,backupName
    call moveTarget
    jp nz,unmoved
installNew:
    ld hl,renamePkt
    call request
    jp nz,restore
    ld hl,destOpen
    call handleOpen
    jr nz,undoNew
    ld hl,sizePkt
    call request
    ld a,(reply)
    cp 6
    jr nz,undoClose
    ld hl,reply+3
    ld de,written
    ld b,4
checkSize:
    ld a,(de)
    cp (hl)
    jr nz,undoClose
    inc hl
    inc de
    djnz checkSize
    call closeFile
    jr nz,undoNew
    ld a,(wasPresent)
    or a
    ret z
    ld hl,eraseBackup
    call request
    ret z
    ld hl,keptText
    ld a,#1a
    jp refuseName
undoClose:
    call closeFile
undoNew:
    ld hl,fileOpen+4
    call moveTarget
    jr nz,recoverManual
restore:
    ld a,(wasPresent)
    or a
    jr z,unmoved
    ld hl,backupName
    ld de,renamePkt+3
    ld bc,12
    ldir
    ld hl,renamePkt
    call request
    jr nz,recoverManual
    ld hl,restoredText
    ld a,#18
    jp refuseName
unmoved:
    ld hl,publishErrorText
    ld a,#17
    jp refuseName
recoverManual:
    ld hl,recoveryText
    ld a,#19
    jp refuseName
; Rename the target to a fixed 11-character temporary or backup name.
moveTarget:
    push hl
    ld a,(renamePkt)
    ld (movePkt),a
    ld a,(nameLen)
    inc a
    ld c,a
    ld b,0
    ld hl,destOpen+4
    ld de,movePkt+3
    ldir
    pop hl
    ld bc,12
    ldir
    ld hl,movePkt
    jp request
wasPresent: db 0
movePkt: db 0,#0f,#43
    ds 109
eraseBackup: db 14,#0e,#43
backupName: db "M4PREV5.BAK",0
backupBusy:
    ld hl,busyText
    ld a,#1c
    jp refuseName
busyText: db "Inspect existing M4PREV5.BAK.",13,10,0
keptText: db "New CPR ready. Backup retained.",13,10,0
restoredText: db "Update failed. Old CPR restored.",13,10,0
publishErrorText: db "Cannot publish. Check folder.",13,10,0
recoveryText: db "Inspect CPR, BAK and TMP on SD.",13,10,0
scanError:
    ld hl,scanText
    ld a,#16
    jp refuseName
nameConflict:
    ld hl,existsText
    ld a,#15
refuseName:
    push hl
    ld (payload),a
    ld a,1
    call sendBlock
    pop hl
    ld a,4
    jp finish
existsText: db "Target already listed.",13,10,0
scanText: db "Cannot confirm directory listing.",13,10,0
suffix: db "CPR"
nameLen: db 0
destOpen: db 0,1,#43,#81
    ds 97
renamePkt: db 0,#0f,#43,"M4NEXT5.TMP",0
    ds 97

align 256
crcTable:
    incbin "crc.bin"
assert $ < #8000
