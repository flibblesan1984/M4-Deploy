# M4 Deploy

Build a cartridge on your PC, send it to an Amstrad Plus over Wi-Fi and launch it through [M4RUN](https://github.com/flibblesan1984/M4RUN). Keep the SD card in the machine between builds.

[Download v1.0.1](https://github.com/flibblesan1984/M4-Deploy/releases/download/v1.0.1/M4-Deploy-v1.0.1.zip) · [Checksums](https://github.com/flibblesan1984/M4-Deploy/releases/download/v1.0.1/SHA256SUMS.txt) · [Protocol and recovery](PROTOCOL.md)

On a real Plus, a 524,556-byte Midnight Run GX update took 26.0 seconds to upload and 49.7 seconds overall through verification and replacement. M4RUN launched the game, the previous high score loaded and no temporary files remained. Timing varies with Wi-Fi and storage. The v1.0.1 package includes the hardware-tested **2.5** receiver, so that is the version shown on the CPC.

## Set up once

- Use an Amstrad Plus with BASIC 1.1 and an M4 WiFi board on the same trusted private network as the PC. For automatic launch install [M4RUN v1.1.0](https://github.com/flibblesan1984/M4RUN/releases/tag/v1.1.0) in a free ROM slot and confirm its startup banner. Use the 16-slot configuration for full 512 KiB cartridges.
- Install Python 3.10 or newer on Windows. Check `python --version`. The sender uses only the standard library.
- Extract the release ZIP. For normal BASIC startup, copy just `M4TEST.BIN`, `DEPLOY.BAS` and `UPDATE.BAS` from `sd` to a dedicated directory on the M4 card. Change to that directory on the Plus before running a loader. Add `STAGE.BAS` for upload only. `CALLPC.BAS` and `WAITPC.BAS` are optional diagnostics. Keep a separate backup of important cartridges and saves.

**Only arm the receiver on a trusted LAN.** The connection is unauthenticated and unencrypted. Anyone who can reach the listener while it is armed could send executable code or replace a cartridge in UPDATE mode. Never forward these ports to the internet.

## Optional startup on power-up

Skip this section for normal BASIC startup. If you want the Plus to listen automatically, back up any existing `AUTOEXEC.BAS` first. **Choose one** of the [prebuilt BASIC files](Optional-Autostart) and copy it to the root of the M4 card as `AUTOEXEC.BAS`. Copy the matching receiver files from `sd` as shown.

| Startup file inside Optional-Autostart | Receiver files | Copy receiver files to | PC command options |
| --- | --- | --- | --- |
| `DEPLOY/AUTOEXEC.BAS` | `M4TEST.BIN`, `DEPLOY.BAS` | Card root | `Deploy IP FILE` |
| `UPDATE/AUTOEXEC.BAS` | `M4TEST.BIN`, `UPDATE.BAS` | Card root | `Deploy IP FILE -Replace` |
| `UPDATE-subfolder/AUTOEXEC.BAS` | `M4TEST.BIN`, `UPDATE.BAS` | `/deploy` | `Deploy IP FILE -Replace` |

The first option refuses existing CPRs. The other two allow replacement. All three were tested on a real Plus. For the subfolder option, create `/deploy` first. Only the startup file goes in the root. The Plus changes directory before starting the receiver, so uploads go into `/deploy` and M4RUN can launch them by filename. On hardware the existing save loaded successfully.

The subfolder startup file contains the following program, saved from Locomotive BASIC with its file header. Use the supplied file or enter the lines in BASIC and save with `SAVE"AUTOEXEC.BAS"` from the card root.

~~~basic
10 |CD,"deploy"
20 RUN"UPDATE.BAS"
~~~

Each boot opens the same one-transfer listening window. ESC cancels it. To restore normal startup, remove the optional startup file or restore the copy you backed up.

## Run a build

> [!WARNING]
> **Keep the M4 web UI closed during transfers.** On real hardware, using the web UI during a transfer has interrupted the connection. Close any M4 browser tabs before sending. Leave them closed through upload, verification, retries and file replacement. For STAGE, wait for the sender to report success. For DEPLOY or UPDATE, also wait for M4RUN to finish launching the cartridge.

1. For manual startup enter `RUN"UPDATE"` on the Plus. With either UPDATE startup file, power on instead. Wait for **Listening**. Each run accepts one transfer. Start within about 30 seconds. ESC cancels.
2. From PowerShell in the extracted folder, run the command below with your M4 address and CPR path.

~~~powershell
.\Test-M4.ps1 Deploy 192.168.1.50 ".\My Game.cpr" -Replace
~~~

For DEPLOY mode omit `-Replace` in PowerShell or `--replace` in Python. The Python equivalent for UPDATE is below.

~~~console
python m4deploy.py --connect 192.168.1.50 --deploy --replace "My Game.cpr"
~~~

3. Check the Plus for the launch result. The PC confirms installation before M4RUN takes over. If needed, try `|M4RUN,"My Game.cpr"` manually. Repeat from step 1 for each build.

| Plus command | PowerShell mode and options | Effect |
| --- | --- | --- |
| `RUN"STAGE"` | `Stage IP FILE` | Verify and install a new CPR without launching |
| `RUN"DEPLOY"` | `Deploy IP FILE` | Install a new CPR and launch |
| `RUN"UPDATE"` | `Deploy IP FILE -Replace` | Install or replace the named CPR and launch |

STAGE and DEPLOY refuse existing destinations. UPDATE verifies a temporary file before moving the old cartridge. Deployment leaves saves alone. M4RUN and the game handle saves for compatible titles. Keep the same filename to reuse a save.

Use a valid RIFF AMS! cartridge. Names may contain ASCII letters, digits, spaces, underscores and hyphens, with no leading or trailing spaces and a maximum of 96 characters including `.cpr`. Avoid Windows device names. The transfer limit is 1 MiB. Launch support depends on M4RUN and the board configuration.

## Add to a build script

Put the tools in a subfolder named `M4-Deploy` beside your PowerShell build script. Add this after your build and validation steps succeed. Set `$env:M4_ADDRESS` to your M4 IP and adjust the output name.

~~~powershell
if (!$env:M4_ADDRESS) { throw 'Set M4_ADDRESS before deploying.' }
$sender = Join-Path $PSScriptRoot 'M4-Deploy\m4deploy.py'
$cart = Join-Path $PSScriptRoot 'build\My Game.cpr'
& python $sender --connect $env:M4_ADDRESS --deploy --replace $cart
if ($LASTEXITCODE) { throw 'M4 deployment failed.' }
~~~

## Troubleshooting

- **Web UI opened during transfer** ? Close the tab and let the sender finish any reconnect attempts. If the transfer fails, wait for the receiver to stop and follow the [recovery instructions](PROTOCOL.md#recovery) before retrying.

- **Connection refused or timeout** — Check the IP and Wi-Fi, then restart the matching loader. TCP port 49407 starts a transfer. Keep both programs running during reconnects on ports 49408 through 49415.
- **Existing file** — Use UPDATE only if you intend to replace that CPR. Inspect any leftover TMP or BAK files using the [recovery instructions](PROTOCOL.md#recovery) before retrying.
- **Verification failure** — Check free space for both copies and the SD card. Add `-Full` for byte-by-byte readback or `-BlockSize 1024` to try smaller blocks. Default verification compares CRC32 after reopening the SD file. The printed SHA-256 identifies the PC input.
- **Verified but no game** — Check M4RUN installation and BASIC memory. Use the matching loaders and binary from the same package.

## Build and test from source

With RASM on PATH, run `python build.py` to generate the receiver and BASIC loaders in `sd`. The release ZIP includes those files ready to use.

For the optional Windows integration suite, supply a CPCSyntaxError installation containing the M4 ROM and `roms/ParaDOS 1-2+.ROM`. Tests use isolated temporary emulator and SD copies. Supply your own ROMs and cartridge. The second command exercises replacement under restricted BASIC memory.

~~~console
python check.py "C:\Emulators\CPCSyntaxError"
python check.py "C:\Emulators\CPCSyntaxError" "game.cpr" UPDATE "M4RUN.ROM" --lowmem
~~~

The suite exercises rollback, CRC failure, filename collisions, reconnects and RAM diagnostics. Rollback was tested in emulation. The successful replacement and launch were also tested on hardware.

By Flibblesan. Thanks to Duke for the M4 board and [M4 examples](https://github.com/M4Duke/M4examples).

## Licence

[MIT](LICENSE) covers M4 Deploy. M4RUN, emulator ROMs, games and the M4 firmware are separate projects and are not included.
