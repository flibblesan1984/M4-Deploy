Optional M4 Deploy startup

Back up any existing AUTOEXEC.BAS. Choose ONE of the following folders and copy its AUTOEXEC.BAS to the M4 card root. Put the two matching receiver files in the location shown.

DEPLOY
  Card root: M4TEST.BIN and DEPLOY.BAS
  Use Deploy for new CPRs only.

UPDATE
  Card root: M4TEST.BIN and UPDATE.BAS
  Use Deploy -Replace for new or existing CPRs.

UPDATE-subfolder
  /deploy/: M4TEST.BIN and UPDATE.BAS
  Use Deploy -Replace. The startup program runs these lines.
  10 |CD,"deploy"
  20 RUN"UPDATE.BAS"
  The uploaded CPR goes into /deploy. M4RUN launches it from there.

Use only on a trusted LAN. Each boot arms an unauthenticated listener for one transfer. ESC cancels. Remove AUTOEXEC.BAS or restore your previous copy to disable autostart.

Test results, 2026-12-29
Both root startup variants worked on a physical Plus. With UPDATE-subfolder on the Plus, the transfer completed, M4RUN launched the CPR and the existing save loaded.
In CPCSyntaxError with ParaDOS and M4 2.0.6, the subfolder test also verified the file at /deploy/counter.cpr and the counter advancing from 1 to 2 in /saves/counter.SAV.
