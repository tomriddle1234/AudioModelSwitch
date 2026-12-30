# Install only the controller's bus-specific configuration. No endpoint/driver changes.
$ErrorActionPreference='Stop'
Set-Location -LiteralPath $PSScriptRoot
$folder='C:\Program Files\EqualizerAPO\config'
$main=Join-Path $folder 'config.txt'
$target=Join-Path $folder 'AudioModelSwitch.txt'
$original=(Get-Content -LiteralPath 'devices.local.json' -Raw -Encoding utf8 | ConvertFrom-Json).apoBaseSha256
if($original -notmatch '^[0-9A-Fa-f]{64}$'){throw 'Set apoBaseSha256 to the SHA256 of your original config.txt backup.'}
if (Get-Process VoicemeeterClient -ErrorAction SilentlyContinue) {throw 'Exit the APO Voicemeeter client before installation.'}
$base=[IO.File]::ReadAllText("$PSScriptRoot\backup\pre-native\config.txt")
if ((Get-FileHash 'backup\pre-native\config.txt').Hash -ne $original) {throw 'Backup differs'}
$expected=$base+[Environment]::NewLine+"Device: Voicemeeter Output A1; Voicemeeter Output A2; Voicemeeter Output A3"+[Environment]::NewLine+"Include: AudioModelSwitch.txt"+[Environment]::NewLine+"Device: all"+[Environment]::NewLine
if ((Get-FileHash $main).Hash -ne $original -and [IO.File]::ReadAllText($main) -cne $expected) {throw 'External changes in config.txt, merge manually'}
if ((Test-Path $target) -and !(Get-Content $target -First 1).StartsWith('# Audio Model Switch - ')){throw 'Name conflict'}
function Write-ApoText([string]$path,[string]$value){
    $temp=$path+'.'+[guid]::NewGuid()+'.tmp'
    [IO.File]::WriteAllText($temp,$value,[Text.UTF8Encoding]::new($false))
    [IO.File]::Move($temp,$path,$true)
}
[Microsoft.Win32.Registry]::SetValue('HKEY_CURRENT_USER\Software\AudioModelSwitch','Routing','0,0,0,0,0,0')
Write-ApoText $target ([IO.File]::ReadAllText("$PSScriptRoot\AudioModelSwitch.txt"))
if([IO.File]::ReadAllText($main) -cne $expected){ Write-ApoText $main $expected }
Get-Content $main
