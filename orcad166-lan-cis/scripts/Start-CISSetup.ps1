[CmdletBinding()]
param([string]$ConfigPath=(Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) 'site.local.json'),[switch]$Preview)
$ErrorActionPreference='Stop'
try {
    if(-not(Test-Path -LiteralPath $ConfigPath)){
        throw 'Missing site.local.json. Copy site.example.json to site.local.json and ask your administrator or AI to fill in the actual share/library settings. Do not put a password in JSON.'
    }
    $config=Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $allowed=@('SharedRoot','Dsn','DbcRelativePath','DatabaseRelativePath','SchematicRelativePath','FootprintRelativePaths','DatasheetRelativePath','DriveLetter','NoMapDrive','NoCredentialPrompt','IniPath','CaptureExe','OutputDirectory')
    $params=@{}
    foreach($property in $config.PSObject.Properties){
        if($property.Name -notin $allowed){throw ('Unknown configuration key: '+$property.Name)}
        $params[$property.Name]=$property.Value
    }
    foreach($name in @('SharedRoot','Dsn','DbcRelativePath','DatabaseRelativePath','SchematicRelativePath','FootprintRelativePaths','DatasheetRelativePath')){
        if(-not $params[$name]){throw ('Missing configuration: '+$name)}
    }
    if($params.SharedRoot -match '\.invalid(\\|$)' -or $params.SharedRoot -match '[<>]'){throw 'Example server is a placeholder. Fill in your actual share first.'}
    foreach($name in @('DbcRelativePath','DatabaseRelativePath','SchematicRelativePath','DatasheetRelativePath','FootprintRelativePaths')){
        foreach($path in @($params[$name])){
            if([IO.Path]::IsPathRooted($path) -or @($path -split '[\\/]') -contains '..'){throw ('Expected a share-relative path without .. : '+$name)}
        }
    }
    $params.Apply=-not $Preview
    & (Join-Path $PSScriptRoot 'Configure-CISClient.ps1') @params
}catch{
    Write-Host ('STOPPED: '+$_.Exception.Message) -ForegroundColor Red
    exit 1
}
