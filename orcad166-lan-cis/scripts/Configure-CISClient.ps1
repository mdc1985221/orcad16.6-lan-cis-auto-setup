[CmdletBinding()]
param(
    [switch]$Apply,
    [Parameter(Mandatory=$true)][string]$SharedRoot,
    [Parameter(Mandatory=$true)][ValidatePattern('^[A-Za-z0-9_-]+$')][string]$Dsn,
    [string]$IniPath,
    [string]$CaptureExe,
    [ValidatePattern('^[D-Zd-z]$')][string]$DriveLetter='G',
    [string]$DbcRelativePath='CIS_LIB\library.dbc',
    [string]$DatabaseRelativePath='CIS_LIB\library.mdb',
    [string]$SchematicRelativePath='SCH_LIB',
    [string[]]$FootprintRelativePaths=@('PCB_LIB\PACKAGES','PCB_LIB\PADSTACK'),
    [string]$DatasheetRelativePath='DATASHEETS',
    [switch]$NoMapDrive,
    [switch]$NoCredentialPrompt,
    [PSCredential]$Credential,
    [string]$OutputDirectory=(Join-Path ([Environment]::GetFolderPath('Desktop')) 'CIS-Setup-Reports')
)
$ErrorActionPreference='Stop'
$SharedRoot=$SharedRoot.TrimEnd('\')
if($SharedRoot -notmatch '^\\\\[^\\]+\\[^\\]+$'){throw 'SharedRoot must be a UNC share root, e.g. \\server\share.'}
New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
$stamp=Get-Date -Format 'yyyyMMdd_HHmmss_fff'
$runDir=Join-Path $OutputDirectory $stamp
New-Item -ItemType Directory -Path $runDir | Out-Null
$log=Join-Path $runDir 'setup.log'
function Log([string]$message){$message | Tee-Object -FilePath $log -Append | Write-Host}
Log 'OrCAD 16.6 LAN CIS client setup. No shared DBC/MDB content will be changed.'

function Read-IniText([string]$path){
    $bytes=[IO.File]::ReadAllBytes($path)
    $encoding=[Text.Encoding]::GetEncoding([Globalization.CultureInfo]::CurrentCulture.TextInfo.ANSICodePage)
    if($bytes.Length -ge 3 -and $bytes[0] -eq 239 -and $bytes[1] -eq 187 -and $bytes[2] -eq 191){$encoding=[Text.UTF8Encoding]::new($true)}
    elseif($bytes.Length -ge 2 -and $bytes[0] -eq 255 -and $bytes[1] -eq 254){$encoding=[Text.Encoding]::Unicode}
    elseif($bytes.Length -ge 2 -and $bytes[0] -eq 254 -and $bytes[1] -eq 255){$encoding=[Text.Encoding]::BigEndianUnicode}
    [pscustomobject]@{Text=[IO.File]::ReadAllText($path,$encoding);Encoding=$encoding;Bytes=$bytes}
}
function Set-IniKey([string]$text,[string]$section,[string]$key,[string]$value){
    $newline=if($text.Contains("`r`n")){"`r`n"}else{"`n"}
    $lines=[Collections.Generic.List[string]]::new()
    foreach($line in [regex]::Split($text,'\r?\n')){$lines.Add($line)}
    $starts=@(for($i=0;$i -lt $lines.Count;$i++){if($lines[$i] -match ('^\s*\['+[regex]::Escape($section)+'\]\s*$')){$i}})
    if($starts.Count -gt 1){throw "Duplicate INI section: $section"}
    if(-not $starts.Count){
        if($lines.Count -and $lines[$lines.Count-1] -ne ''){$lines.Add('')}
        $lines.Add('['+$section+']');$lines.Add($key+'='+$value)
    } else {
        $start=$starts[0];$end=$lines.Count
        for($i=$start+1;$i -lt $lines.Count;$i++){if($lines[$i] -match '^\s*\['){$end=$i;break}}
        $matchesAt=@(for($i=$start+1;$i -lt $end;$i++){if($lines[$i] -match ('^\s*'+[regex]::Escape($key)+'\s*=')){$i}})
        if($matchesAt.Count -gt 1){throw "Duplicate INI key: $section/$key"}
        if($matchesAt.Count){$lines[$matchesAt[0]]=$key+'='+$value}else{$lines.Insert($end,$key+'='+$value)}
    }
    return [string]::Join($newline,$lines)
}
function Add-IniDirectory([string]$text,[string]$section,[string]$path){
    $inside=$false;$used=@();$present=$false
    foreach($line in [regex]::Split($text,'\r?\n')){
        if($line -match '^\s*\[([^\]]+)\]'){$inside=$Matches[1].Trim() -eq $section;continue}
        if($inside -and $line -match '^\s*Dir(\d+)\s*=(.*)$'){
            $used += [int]$Matches[1]
            if($Matches[2].Trim().TrimEnd('\') -eq $path.TrimEnd('\')){$present=$true}
        }
    }
    if($present){return $text}
    $number=0;while($number -in $used){$number++}
    return Set-IniKey $text $section ('Dir'+$number) $path
}

try {
    # Discover executable from the process, CDSROOT, App Paths, then installation roots.
    if(-not $CaptureExe){
        $running=@(Get-Process -Name Capture -ErrorAction SilentlyContinue | ForEach-Object {try{$_.Path}catch{}} | Where-Object {$_} | Select-Object -Unique)
        if($running.Count -eq 1){$CaptureExe=$running[0]}
    }
    if(-not $CaptureExe -and $env:CDSROOT){$candidate=Join-Path $env:CDSROOT 'tools\capture\Capture.exe';if(Test-Path -LiteralPath $candidate){$CaptureExe=$candidate}}
    if(-not $CaptureExe){
        $candidates=@()
        foreach($h in @([Microsoft.Win32.RegistryHive]::CurrentUser,[Microsoft.Win32.RegistryHive]::LocalMachine)){
            foreach($v in @([Microsoft.Win32.RegistryView]::Registry32,[Microsoft.Win32.RegistryView]::Registry64)){
                $b=$null;$k=$null
                try{$b=[Microsoft.Win32.RegistryKey]::OpenBaseKey($h,$v);$k=$b.OpenSubKey('SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\Capture.exe');if($k){$p=[string]$k.GetValue('');if(Test-Path -LiteralPath $p){$candidates += $p}}}catch{}finally{if($k){$k.Dispose()};if($b){$b.Dispose()}}
            }
        }
        foreach($root in @('C:\Cadence','D:\Cadence','C:\Cadence\SPB_16.6','D:\Cadence\SPB_16.6','C:\Cadence\SPB_17.4','D:\Cadence\SPB_17.4')){
            $p=Join-Path $root 'tools\capture\Capture.exe';if(Test-Path -LiteralPath $p){$candidates += $p}
            if($root -match '^[CD]:\\Cadence$' -and (Test-Path -LiteralPath $root)){
                Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue | ForEach-Object {$p=Join-Path $_.FullName 'tools\capture\Capture.exe';if(Test-Path -LiteralPath $p){$candidates += $p}}
            }
        }
        $candidates=@($candidates | Select-Object -Unique)
        if($candidates.Count -eq 1){$CaptureExe=$candidates[0]}else{throw ('Cannot uniquely identify Capture.exe. AI must discover it and pass -CaptureExe. Candidates: '+($candidates -join '; '))}
    }
    if(-not (Test-Path -LiteralPath $CaptureExe -PathType Leaf)){throw 'Capture.exe was not found.'}
    $CaptureExe=(Get-Item -LiteralPath $CaptureExe).FullName
    $captureDir=Split-Path -Parent $CaptureExe
    $captureRoot=Split-Path -Parent (Split-Path -Parent $captureDir)
    $version=(Get-Item -LiteralPath $CaptureExe).VersionInfo.ProductVersion
    Log ('Capture: '+$CaptureExe+'; Version: '+$version)
    # Only this validated 32-bit product family is automated.
    if($version -notmatch '^16\.6(\D|$)'){throw 'Automatic writes are limited to Capture 16.6. AI must verify another version before adapting this workflow.'}
    $iniEvidence='Explicit path supplied by operator/AI'
    if(-not $IniPath){
        $iniEvidence='Unique HOME cdssetup candidate; confirm in Session Log after restart'
        $homeRoot=[Environment]::GetEnvironmentVariable('HOME')
        if($homeRoot){$setup=Join-Path $homeRoot 'cdssetup\OrCAD_Capture'}else{$setup=$null}
        $iniCandidates=@()
        if($setup -and (Test-Path -LiteralPath $setup)){
            $iniCandidates=@(Get-ChildItem -LiteralPath $setup -Filter Capture.ini -Recurse -File | Where-Object {$_.Directory.Name -match '^16\.6'} | Select-Object -ExpandProperty FullName)
        }
        if($iniCandidates.Count -eq 1){$IniPath=$iniCandidates[0]}
        else{throw ('Cannot uniquely identify active Capture.ini. AI must inspect Session Log and pass -IniPath. HOME candidates: '+($iniCandidates -join '; '))}
    }
    if(-not(Test-Path -LiteralPath $IniPath -PathType Leaf)){throw 'The selected INI does not exist. No empty replacement will be created.'}
    $IniPath=(Get-Item -LiteralPath $IniPath).FullName
    Log ('INI: '+$IniPath+'; Evidence: '+$iniEvidence)
    $demo=Join-Path $captureDir 'samples\DemoBENCHACC.DBC'
    if(-not(Test-Path -LiteralPath $demo -PathType Leaf)){throw 'Installed DemoBENCHACC.DBC was not found; AI must inspect this installation.'}
    $ini=Read-IniText $IniPath

    try {$accessible=Test-Path -LiteralPath (Join-Path $SharedRoot $DbcRelativePath)}catch{$accessible=$false}
    if(-not $accessible){
        if(-not $Apply){throw 'Shared DBC is inaccessible. Apply mode can ask for credentials; preview makes no network connection changes.'}
        if(-not $Credential){
            if($NoCredentialPrompt){throw 'Share access failed and credential prompt was disabled.'}
            $Credential=Get-Credential -Message ('Enter the LAN share account for '+$SharedRoot)
        }
        if(-not $Credential){throw 'Credential entry was cancelled.'}
        # The temporary drive establishes access without placing the password in a command line or log.
        $authDrive='CISAuth'+(Get-Random -Maximum 999999)
        New-PSDrive -Name $authDrive -PSProvider FileSystem -Root $SharedRoot -Credential $Credential -Scope Script | Out-Null
        if(-not(Test-Path -LiteralPath (Join-Path $SharedRoot $DbcRelativePath))){throw 'Share authentication did not make the UNC path accessible.'}
    }
    foreach($relative in (@($DatabaseRelativePath,$SchematicRelativePath,$DatasheetRelativePath)+$FootprintRelativePaths)){if(-not(Test-Path -LiteralPath (Join-Path $SharedRoot $relative))){throw ('Missing required shared path: '+$relative)}}
    [xml]$dbc=[IO.File]::ReadAllText((Join-Path $SharedRoot $DbcRelativePath))
    if($dbc.CFGManager.DSNName -ne $dsn){throw 'Shared DBC DSN differs from the configured DSN; no automatic rewrite will be performed.'}
    $dbcHash=(Get-FileHash -LiteralPath (Join-Path $SharedRoot $DbcRelativePath)).Hash
    $mdb=Join-Path $SharedRoot $DatabaseRelativePath

    $lm=[Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine,[Microsoft.Win32.RegistryView]::Registry32)
    try {
        $odbc=$lm.OpenSubKey('SOFTWARE\ODBC\ODBCINST.INI')
        if(-not $odbc){throw 'No 32-bit ODBC driver registry was found.'}
        try {$driverNames=@($odbc.GetSubKeyNames() | Where-Object {$_ -match '^Microsoft Access Driver.*mdb'})}finally{$odbc.Dispose()}
        if('Microsoft Access Driver (*.mdb)' -in $driverNames){$driverName='Microsoft Access Driver (*.mdb)'}elseif($driverNames.Count -eq 1){$driverName=$driverNames[0]}else{throw 'No unique supported 32-bit Access ODBC driver. Install/repair a compatible driver first.'}
        $driverKey=$lm.OpenSubKey('SOFTWARE\ODBC\ODBCINST.INI\'+$driverName)
        try {$driverPath=[string]$driverKey.GetValue('Driver')}finally{$driverKey.Dispose()}
        if(-not $driverPath){throw 'The selected 32-bit Access driver has no Driver value.'}
    } finally {$lm.Dispose()}
    Log ('32-bit Access driver: '+$driverName)

    $text=Set-IniKey $ini.Text 'Part Management' 'Configuration File' (Join-Path $SharedRoot $DbcRelativePath)
    $text=Set-IniKey $text 'Part Management' 'DemoConfiguration File' $demo
    $text=Set-IniKey $text 'Footprint Viewer Type' 'Type' 'Allegro'
    $text=Add-IniDirectory $text 'Part Library Directories' (Join-Path $SharedRoot $SchematicRelativePath)
    $systemSymbols=Join-Path $captureRoot 'share\pcb\pcb_lib\symbols'
    $footprintPaths=@($FootprintRelativePaths | ForEach-Object {Join-Path $SharedRoot $_})
    foreach($path in (@($systemSymbols)+$footprintPaths)){
        if(Test-Path -LiteralPath $path){$text=Add-IniDirectory $text 'Allegro Footprints' $path}
    }
    $plan=[pscustomobject]@{Mode=if($Apply){'Apply'}else{'Preview'};CaptureExe=$CaptureExe;Version=$version;IniPath=$IniPath;IniEvidence=$iniEvidence;SharedRoot=$SharedRoot;Dsn=$dsn;DsnScope='CurrentUser / Registry32';DBQ=$mdb;Driver=$driverName;IniChanges=($text -cne $ini.Text);DriveLetter=if($NoMapDrive){'Not requested'}else{$DriveLetter};SharedContentChanges='None';RunDirectory=$runDir}
    $plan | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $runDir 'plan.json') -Encoding UTF8
    $plan | Format-List | Out-String | ForEach-Object {Log $_}
    if(-not $Apply){Log 'Preview only. To configure this PC, run again with -Apply.';return}
    if(Get-Process -Name Capture -ErrorAction SilentlyContinue){throw 'Capture is open. Save designs and exit normally before applying. The process will not be killed.'}
    if([IO.File]::ReadAllText($IniPath,$ini.Encoding) -cne $ini.Text){throw 'INI changed after preparation. No configuration writes performed.'}

    # Back up exactly the user DSN entries we may modify, preserving registry value types.
    $cu=[Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::CurrentUser,[Microsoft.Win32.RegistryView]::Registry32)
    $dsnSub='SOFTWARE\ODBC\ODBC.INI\'+$dsn
    $sourcesSub='SOFTWARE\ODBC\ODBC.INI\ODBC Data Sources'
    $oldKey=$cu.OpenSubKey($dsnSub)
    $oldValues=@()
    $oldExisted=$null -ne $oldKey
    if($oldKey){try{foreach($n in $oldKey.GetValueNames()){$oldValues += [pscustomobject]@{Name=$n;Value=$oldKey.GetValue($n,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames);Kind=[string]$oldKey.GetValueKind($n)}}}finally{$oldKey.Dispose()}}
    $sourceKey=$cu.OpenSubKey($sourcesSub);$oldSourceExists=$false;$oldSource=$null;$oldSourceKind='String'
    if($sourceKey){try{$oldSourceExists=$dsn -in $sourceKey.GetValueNames();if($oldSourceExists){$oldSource=$sourceKey.GetValue($dsn);$oldSourceKind=[string]$sourceKey.GetValueKind($dsn)}}finally{$sourceKey.Dispose()}}
    $backup=[pscustomobject]@{Dsn=$dsn;Scope='CurrentUser';RegistryView='Registry32';Existed=$oldExisted;Values=$oldValues;SourceExisted=$oldSourceExists;SourceValue=$oldSource;SourceKind=$oldSourceKind}
    $backup | Export-Clixml -LiteralPath (Join-Path $runDir 'user-dsn-before.clixml')
    [IO.File]::WriteAllBytes((Join-Path $runDir 'Capture.ini.before'),$ini.Bytes)
    $mutationStarted=$false
    try {
        $mutationStarted=$true
        $newKey=$cu.CreateSubKey($dsnSub)
        try {
            $newKey.SetValue('Driver',$driverPath,[Microsoft.Win32.RegistryValueKind]::String)
            $newKey.SetValue('DBQ',$mdb,[Microsoft.Win32.RegistryValueKind]::String)
            $newKey.SetValue('FIL','MS Access;',[Microsoft.Win32.RegistryValueKind]::String)
            $newKey.SetValue('DriverId',25,[Microsoft.Win32.RegistryValueKind]::DWord)
            $newKey.SetValue('SafeTransactions',0,[Microsoft.Win32.RegistryValueKind]::DWord)
        } finally {$newKey.Dispose()}
        $newSource=$cu.CreateSubKey($sourcesSub);try{$newSource.SetValue($dsn,$driverName,[Microsoft.Win32.RegistryValueKind]::String)}finally{$newSource.Dispose()}
        if($text -cne $ini.Text){[IO.File]::WriteAllText($IniPath,$text,$ini.Encoding)}
        if([IO.File]::ReadAllText($IniPath,$ini.Encoding) -cne $text){throw 'INI read-back verification failed.'}
        $checker=Join-Path $PSScriptRoot 'Test-CISClient.ps1'
        $checkParameters=@{IniPath=$IniPath;CaptureRoot=$captureRoot;SharedRoot=$SharedRoot;Dsn=$dsn;DbcRelativePath=$DbcRelativePath;DatabaseRelativePath=$DatabaseRelativePath;SchematicRelativePath=$SchematicRelativePath;FootprintRelativePaths=$FootprintRelativePaths;DatasheetRelativePath=$DatasheetRelativePath}
        $parametersJson=$checkParameters | ConvertTo-Json -Compress
        $parametersEncoded=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($parametersJson))
        $checkCode='$o=([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('''+$parametersEncoded+''')) | ConvertFrom-Json); $p=@{}; $o.PSObject.Properties | ForEach-Object {$p[$_.Name]=$_.Value}; & '+"'"+$checker.Replace("'","''")+"'"+' @p'
        $encoded=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($checkCode))
        $checkLog=Join-Path $runDir 'verification.txt'
        & (Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe') -NoProfile -NonInteractive -EncodedCommand $encoded 2>&1 | Out-File -LiteralPath $checkLog -Encoding utf8
        if($LASTEXITCODE -ne 0){throw ('Client verification failed; see '+$checkLog)}
        if((Get-FileHash -LiteralPath (Join-Path $SharedRoot $DbcRelativePath)).Hash -ne $dbcHash){throw 'Shared DBC changed concurrently; inspect before accepting this client configuration.'}
    } catch {
        $cause=$_
        if($mutationStarted){
            [IO.File]::WriteAllBytes($IniPath,$ini.Bytes)
            if($oldExisted){
                $restore=$cu.CreateSubKey($dsnSub)
                try{
                    foreach($changedName in @('Driver','DBQ','FIL','DriverId','SafeTransactions')){if($changedName -notin @($oldValues | ForEach-Object {$_.Name})){$restore.DeleteValue($changedName,$false)}}
                    foreach($v in $oldValues){$restore.SetValue($v.Name,$v.Value,[Enum]::Parse([Microsoft.Win32.RegistryValueKind],$v.Kind))}
                }finally{$restore.Dispose()}
            }else{$cu.DeleteSubKeyTree($dsnSub,$false)}
            $restoreSource=$cu.CreateSubKey($sourcesSub);try{if($oldSourceExists){$restoreSource.SetValue($dsn,$oldSource,[Enum]::Parse([Microsoft.Win32.RegistryValueKind],$oldSourceKind))}else{$restoreSource.DeleteValue($dsn,$false)}}finally{$restoreSource.Dispose()}
            Log 'INI and user DSN were rolled back after a verification/write failure.'
        }
        throw $cause
    } finally {$cu.Dispose()}

    # Optional convenience mapping; all actual settings use UNC and do not depend on G.
    if(-not $NoMapDrive){
        $occupied=Get-PSDrive -Name $DriveLetter -ErrorAction SilentlyContinue
        if($occupied){Log ($DriveLetter+': already exists; left unchanged. Configuration uses UNC.')}
        else{
            try{
                $argsMap=@{Name=$DriveLetter;PSProvider='FileSystem';Root=$SharedRoot;Persist=$true;Scope='Global'}
                if($Credential){$argsMap.Credential=$Credential}
                New-PSDrive @argsMap | Out-Null
                Log ('Mapped '+$DriveLetter+': to '+$SharedRoot)
            }catch{Log ('Optional drive mapping failed; UNC configuration passed: '+$_.Exception.Message)}
        }
    }
    Log 'SUCCESS: local INI and 32-bit current-user DSN configured; read-only verification passed.'
    Log ('Reports and rollback backups: '+$runDir)
    Log 'Start Capture and confirm INI File Location, then test placement and an existing datasheet.'
} catch {
    Log ('STOPPED: '+$_.Exception.Message)
    Log ('Report directory: '+$runDir)
    exit 1
}
