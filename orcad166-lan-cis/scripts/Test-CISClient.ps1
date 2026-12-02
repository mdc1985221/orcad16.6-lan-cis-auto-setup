param(
    [Parameter(Mandatory=$true)][string]$SharedRoot,
    [Parameter(Mandatory=$true)][string]$Dsn,
    [string]$IniPath,
    [string]$CaptureRoot,
    [string]$DbcRelativePath='CIS_LIB\library.dbc',
    [string]$DatabaseRelativePath='CIS_LIB\library.mdb',
    [string]$SchematicRelativePath='SCH_LIB',
    [string[]]$FootprintRelativePaths=@('PCB_LIB\PACKAGES','PCB_LIB\PADSTACK'),
    [string]$DatasheetRelativePath='DATASHEETS'
)
$ErrorActionPreference = 'Stop'
$results = [Collections.Generic.List[object]]::new()
function Result($check, $status, $detail) {
    $results.Add([pscustomobject]@{Check=$check;Status=$status;Detail=[string]$detail})
}
foreach ($relative in (@($DbcRelativePath,$DatabaseRelativePath,$SchematicRelativePath,$DatasheetRelativePath)+$FootprintRelativePaths)) {
    $path = Join-Path $SharedRoot $relative
    try { if (Test-Path -LiteralPath $path) { Result $relative 'PASS' $path } else { Result $relative 'FAIL' $path } }
    catch { Result $relative 'FAIL' $_.Exception.Message }
}
try {
    [xml]$dbc = [IO.File]::ReadAllText((Join-Path $SharedRoot $DbcRelativePath))
    if ($dbc.CFGManager.DSNName -eq $Dsn) { Result 'DBC DSN' 'PASS' $Dsn } else { Result 'DBC DSN' 'FAIL' $dbc.CFGManager.DSNName }
    $links=@($dbc.SelectNodes('//DbFieldDef') | Where-Object {$_.Browse -eq '1'} | ForEach-Object {$_.DBFieldName} | Select-Object -Unique)
    Result 'Browsable fields' 'INFO' ($links -join ', ')
} catch { Result 'DBC XML' 'FAIL' $_.Exception.Message }

$dsnDbq=@{}
foreach ($hive in @([Microsoft.Win32.RegistryHive]::CurrentUser,[Microsoft.Win32.RegistryHive]::LocalMachine)) {
    $base=$null; $key=$null
    try {
        $base=[Microsoft.Win32.RegistryKey]::OpenBaseKey($hive,[Microsoft.Win32.RegistryView]::Registry32)
        $key=$base.OpenSubKey('SOFTWARE\ODBC\ODBC.INI\'+$Dsn)
        if ($key) {
            $dbq=[string]$key.GetValue('DBQ')
            $dsnDbq[[string]$hive]=$dbq
            Result ('32-bit DSN '+$hive) 'INFO' ('DBQ='+$dbq+'; Driver='+$key.GetValue('Driver'))
        }
    } catch { Result ('32-bit DSN '+$hive) 'FAIL' $_.Exception.Message }
    finally { if($key){$key.Dispose()}; if($base){$base.Dispose()} }
}
if (-not $dsnDbq.Count) { Result '32-bit DSN' 'FAIL' 'No matching User/System DSN was found.' }
if ($dsnDbq.Count -eq 2 -and $dsnDbq['CurrentUser'] -ne $dsnDbq['LocalMachine']) { Result 'DSN precedence' 'WARN' 'User and System DSNs differ; User DSN may shadow System DSN.' }

# Always use a 32-bit child for Jet/ODBC; do not rely on parent process bitness.
$dsnLiteral=$Dsn.Replace("'","''")
$connectionCode=@'
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
$c=New-Object -ComObject ADODB.Connection
$c.Mode=1
try {
    $c.Open('DSN=__DSN__;')
    $s=$c.OpenSchema(20)
    $tables=@()
    while(-not $s.EOF){
        if([string]$s.Fields.Item('TABLE_TYPE').Value -eq 'TABLE'){$tables += [string]$s.Fields.Item('TABLE_NAME').Value}
        $s.MoveNext()
    }
    $s.Close()
    [pscustomobject]@{Success=$true;Tables=$tables} | ConvertTo-Json -Compress
} catch { [pscustomobject]@{Success=$false;Error=$_.Exception.Message} | ConvertTo-Json -Compress }
finally {if($c.State){$c.Close()}}
'@
$connectionCode=$connectionCode.Replace('__DSN__',$dsnLiteral)
try {
    $ps32=Join-Path $env:WINDIR 'SysWOW64\WindowsPowerShell\v1.0\powershell.exe'
    if(-not (Test-Path -LiteralPath $ps32)){ $ps32=Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe' }
    $encoded=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($connectionCode))
    $connection=(& $ps32 -NoProfile -NonInteractive -EncodedCommand $encoded | Out-String) | ConvertFrom-Json
    if($connection.Success){Result '32-bit ADODB connect' 'PASS' ($connection.Tables -join ', ')}
    else{Result '32-bit ADODB connect' 'FAIL' $connection.Error}
} catch { Result '32-bit ADODB connect' 'FAIL' $_.Exception.Message }

if ($IniPath) {
    try {
        # ANSI is common in Capture 16.6 INIs; ASCII keys are unchanged.
        $ansi=[Text.Encoding]::GetEncoding([Globalization.CultureInfo]::CurrentCulture.TextInfo.ANSICodePage)
        $ini=[IO.File]::ReadAllLines($IniPath,$ansi)
        $section=''; $settings=@{}
        foreach($line in $ini){
            if($line -match '^\s*\[([^\]]+)\]'){ $section=$Matches[1].Trim(); continue }
            if($section -notin @('Part Management','Footprint Viewer Type','Part Library Directories','Allegro Footprints')){continue}
            if($line -match '^\s*([^;#][^=]*?)=(.*)$') {
                $key=$section+'/'+$Matches[1].Trim(); $value=$Matches[2].Trim()
                if($settings.ContainsKey($key)){Result ('Duplicate INI key '+$key) 'WARN' $value}
                $settings[$key]=$value
            }
        }
        foreach($key in @('Part Management/Configuration File','Part Management/DemoConfiguration File')) {
            $value=$settings[$key]
            if(-not $value){Result $key 'FAIL' 'Missing'; continue}
            $expanded=$value
            if($CaptureRoot){$expanded=$expanded.Replace('$CDSROOT',$CaptureRoot.TrimEnd('\'))}
            if($value.StartsWith('=')){Result $key 'FAIL' ('Double equals: '+$value)}
            elseif(Test-Path -LiteralPath $expanded){
                Result $key 'PASS' $expanded
                if($key -eq 'Part Management/Configuration File'){
                    $expected=Join-Path $SharedRoot $DbcRelativePath
                    if((Get-FileHash -LiteralPath $expanded).Hash -ne (Get-FileHash -LiteralPath $expected).Hash){Result 'Selected DBC content' 'WARN' 'INI-selected DBC differs from the expected shared DBC; verify the intended library.'}
                    else{Result 'Selected DBC content' 'PASS' 'Matches expected shared DBC.'}
                }
            }
            else{Result $key 'FAIL' ('Missing or unresolved path: '+$expanded)}
        }
        if($settings['Part Management/Configuration File'] -eq $settings['Part Management/DemoConfiguration File']){Result 'Demo configuration' 'WARN' 'Formal and demo paths are identical; compare with the site configuration.'}
        if($settings['Footprint Viewer Type/Type'] -ne 'Allegro'){Result 'Footprint viewer' 'WARN' 'Expected Allegro for this site.'}
        foreach($prefix in @('Part Library Directories/','Allegro Footprints/')){
            $keys=@($settings.Keys | Where-Object { $_.StartsWith($prefix) -and $_ -match '/Dir\d+$' })
            if(-not $keys.Count){Result $prefix 'WARN' 'No directory entries.'}
            foreach($key in $keys){
                $p=$settings[$key]; if($CaptureRoot){$p=$p.Replace('$CDSROOT',$CaptureRoot.TrimEnd('\'))}
                if(Test-Path -LiteralPath $p){Result $key 'PASS' $p}else{Result $key 'WARN' ('Missing or unresolved: '+$p)}
            }
        }
        Result 'INI selection' 'INFO' 'Confirm this exact file in Capture Session Log; path existence cannot prove it is active.'
    } catch {Result 'INI inspection' 'FAIL' $_.Exception.Message}
} else {Result 'INI inspection' 'WARN' 'Supply -IniPath from Capture Session Log to inspect the active configuration.'}
if($CaptureRoot){
    $exe=Join-Path $CaptureRoot 'tools\capture\Capture.exe'
    if(Test-Path -LiteralPath $exe){Result 'Capture executable' 'PASS' $exe}else{Result 'Capture executable' 'WARN' $exe}
}
$results | Format-Table -Wrap -AutoSize
if(@($results | Where-Object Status -eq 'FAIL').Count){exit 1}
