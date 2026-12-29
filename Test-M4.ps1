param(
    [Parameter(Mandatory=$true,Position=0)]
    [ValidateSet('Connect','Listen','Stage','Deploy')]
    [string]$Mode,
    [Parameter(Mandatory=$true,Position=1)]
    [ipaddress]$Address,
    [Parameter(Position=2)]
    [string]$File,
    [ValidateSet(128,256,512,1024,2048)]
    [int]$BlockSize=2048,
    [switch]$Full,
    [switch]$Replace
)
$ErrorActionPreference='Stop'
$python=(Get-Command python.exe -CommandType Application -ErrorAction Stop).Source
if ($python -like '*\WindowsApps\python.exe') {
    $installed=Get-ChildItem -Path "$env:LOCALAPPDATA\Python\pythoncore-*\python.exe" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($installed) { $python=$installed.FullName }
}
$action='--'+$Mode.ToLowerInvariant()
$stage=$Mode -in 'Stage','Deploy'
if ($stage) { $Mode='Connect' }
$cli=@((Join-Path $PSScriptRoot 'm4deploy.py'),('--'+$Mode.ToLowerInvariant()),$Address.ToString())
if ($stage) {
    $cli += @($action,'--block',$BlockSize.ToString())
    if ($Full) { $cli += '--full' }
}
if ($Replace) { $cli += '--replace' }
if ($File) { $cli += (Resolve-Path -LiteralPath $File).Path }
& $python @cli
exit $LASTEXITCODE
