[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$RomPath,

    [Parameter(Mandatory = $true)]
    [string]$TemplatePath,

    [Parameter(Mandatory = $true)]
    [string]$OutputPath
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$ExpectedTemplateSha256 = '66dfa2bf025cd1a4177e3bb3f9534ccd116ab2e9be7ebbe54aa28be9cf2ce3e6'
$ExpectedRomSha256 = '30314d1ce44a8d262ef8adf0ecf2552d9b20b13763686381c57a697bd56039f3'
$ExpectedRomCrc32 = [uint32]4095022164 # 0xF4151454
$ZeroRomCrc32 = [uint32]2129186253     # 0x7EE8CDCD
$RomLength = 131072
$ManifestMagic = [byte[]](0x53, 0x43, 0x50, 0x31) # SCP1
$PatchMagic = [Text.Encoding]::ASCII.GetBytes('SCPU128ROMPATCH1')
$PatchVersion = [uint32]1
$PatchStateTemplate = [uint32]0
$PatchStateReady = [uint32]559500370 # 0x21594C52
$PatchRecordLength = 48

function Stop-WithError([string]$Message) {
    throw $Message
}

function Get-U32([byte[]]$Bytes, [int]$Offset) {
    if ($Offset -lt 0 -or $Offset + 4 -gt $Bytes.Length) {
        Stop-WithError 'Unexpected end of file while reading a 32-bit field.'
    }
    return [BitConverter]::ToUInt32($Bytes, $Offset)
}

function Set-U32([byte[]]$Bytes, [int]$Offset, [uint32]$Value) {
    if ($Offset -lt 0 -or $Offset + 4 -gt $Bytes.Length) {
        Stop-WithError 'Unexpected end of file while writing a 32-bit field.'
    }
    [byte[]]$encoded = [BitConverter]::GetBytes($Value)
    [Array]::Copy($encoded, 0, $Bytes, $Offset, 4)
}

function New-Crc32Table {
    [uint32[]]$table = New-Object 'UInt32[]' 256
    [uint32]$poly = 3988292384 # 0xEDB88320
    for ($n = 0; $n -lt 256; $n++) {
        [uint32]$value = $n
        for ($bit = 0; $bit -lt 8; $bit++) {
            if (($value -band 1) -ne 0) {
                $value = [uint32](($value -shr 1) -bxor $poly)
            } else {
                $value = [uint32]($value -shr 1)
            }
        }
        $table[$n] = $value
    }
    return ,$table
}

$script:Crc32Table = New-Crc32Table

function Get-Crc32([byte[]]$Bytes, [int]$Offset, [int]$Count) {
    if ($Offset -lt 0 -or $Count -lt 0 -or $Offset + $Count -gt $Bytes.Length) {
        Stop-WithError 'CRC range lies outside the file.'
    }
    [uint32]$crc = [uint32]::MaxValue
    for ($i = $Offset; $i -lt $Offset + $Count; $i++) {
        $index = [int](($crc -bxor [uint32]$Bytes[$i]) -band 0xFF)
        $crc = [uint32](($crc -shr 8) -bxor $script:Crc32Table[$index])
    }
    return [uint32]($crc -bxor [uint32]::MaxValue)
}

function Get-HeaderCrc([byte[]]$Bytes, [int]$ManifestOffset, [int]$SegmentCount) {
    $tableBytes = $SegmentCount * 12
    [byte[]]$covered = New-Object byte[] (16 + $tableBytes)
    [Array]::Copy($Bytes, $ManifestOffset, $covered, 0, 16)
    [Array]::Copy($Bytes, $ManifestOffset + 20, $covered, 16, $tableBytes)
    return Get-Crc32 $covered 0 $covered.Length
}

function Get-Sha256([byte[]]$Bytes) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        return (($sha.ComputeHash($Bytes) | ForEach-Object { $_.ToString('x2') }) -join '')
    } finally {
        $sha.Dispose()
    }
}

function Find-Pattern([byte[]]$Bytes, [byte[]]$Pattern) {
    $hits = New-Object 'System.Collections.Generic.List[int]'
    for ($i = 0; $i -le $Bytes.Length - $Pattern.Length; $i++) {
        $match = $true
        for ($j = 0; $j -lt $Pattern.Length; $j++) {
            if ($Bytes[$i + $j] -ne $Pattern[$j]) {
                $match = $false
                break
            }
        }
        if ($match) { $hits.Add($i) }
    }
    return $hits.ToArray()
}

function Test-ByteRange([byte[]]$Bytes, [int]$Offset, [int]$Count, [byte]$Value) {
    if ($Offset -lt 0 -or $Count -lt 0 -or $Offset + $Count -gt $Bytes.Length) {
        return $false
    }
    for ($i = $Offset; $i -lt $Offset + $Count; $i++) {
        if ($Bytes[$i] -ne $Value) { return $false }
    }
    return $true
}

function Get-ManifestCandidate([byte[]]$Bytes, [int]$Offset) {
    if ($Offset -lt 0 -or $Offset + 44 -gt $Bytes.Length) { return $null }
    if ((Get-U32 $Bytes ($Offset + 4)) -ne 1) { return $null }
    $segmentCount = [int](Get-U32 $Bytes ($Offset + 8))
    if ($segmentCount -ne 2) { return $null }
    if ((Get-HeaderCrc $Bytes $Offset $segmentCount) -ne (Get-U32 $Bytes ($Offset + 16))) {
        return $null
    }

    $runtimeDest = Get-U32 $Bytes ($Offset + 20)
    $runtimeLen = [int](Get-U32 $Bytes ($Offset + 24))
    $runtimeCrc = Get-U32 $Bytes ($Offset + 28)
    $romDest = Get-U32 $Bytes ($Offset + 32)
    $romLen = [int](Get-U32 $Bytes ($Offset + 36))
    $romCrc = Get-U32 $Bytes ($Offset + 40)
    $entry = Get-U32 $Bytes ($Offset + 12)

    if ($runtimeDest -ne 0 -or $runtimeLen -lt 1 -or $runtimeLen -gt 32768) { return $null }
    if ($romDest -ne [uint32]82837504 -or $romLen -ne $RomLength) { return $null }
    if ($entry -ge [uint32]$runtimeLen) { return $null }

    $runtimeOffset = $Offset + 44
    $romOffset = $runtimeOffset + $runtimeLen
    $totalLength = 44 + $runtimeLen + $romLen
    $paddedLength = [int](($totalLength + 255) -band (-bnot 255))
    if ($Offset + $paddedLength -gt $Bytes.Length) { return $null }
    if ((Get-Crc32 $Bytes $runtimeOffset $runtimeLen) -ne $runtimeCrc) { return $null }
    if (-not (Test-ByteRange $Bytes ($Offset + $totalLength) ($paddedLength - $totalLength) 0xFF)) {
        return $null
    }

    return [pscustomobject]@{
        Offset = $Offset
        RuntimeOffset = $runtimeOffset
        RuntimeLength = $runtimeLen
        RomOffset = $romOffset
        RomLength = $romLen
        RomCrc = $romCrc
        PaddedLength = $paddedLength
    }
}

function Find-Manifest([byte[]]$Bytes) {
    $valid = @()
    foreach ($offset in @(Find-Pattern $Bytes $ManifestMagic)) {
        $candidate = Get-ManifestCandidate $Bytes $offset
        if ($null -ne $candidate) { $valid += $candidate }
    }
    if ($valid.Count -ne 1) {
        Stop-WithError ("Template must contain exactly one valid SCPU APPL manifest; found {0}." -f $valid.Count)
    }
    return $valid[0]
}

function Get-PatchRecord([byte[]]$Bytes) {
    $hits = @(Find-Pattern $Bytes $PatchMagic)
    if ($hits.Count -ne 1) {
        Stop-WithError ("Template must contain exactly one ROM patch record; found {0}." -f $hits.Count)
    }
    $offset = [int]$hits[0]
    if ($offset + $PatchRecordLength -gt $Bytes.Length) {
        Stop-WithError 'ROM patch record is truncated.'
    }
    return [pscustomobject]@{
        Offset = $offset
        Version = Get-U32 $Bytes ($offset + 16)
        State = Get-U32 $Bytes ($offset + 20)
        ApplLength = Get-U32 $Bytes ($offset + 24)
        ApplCrc = Get-U32 $Bytes ($offset + 28)
        ApplCrcInv = Get-U32 $Bytes ($offset + 32)
        RomLength = Get-U32 $Bytes ($offset + 36)
        RomCrc = Get-U32 $Bytes ($offset + 40)
        RomCrcInv = Get-U32 $Bytes ($offset + 44)
    }
}

function Test-OuterContainer([byte[]]$Bytes) {
    if ($Bytes.Length -lt 12) { Stop-WithError 'Template is too short to be a U2P container.' }
    $load = Get-U32 $Bytes 0
    $length = Get-U32 $Bytes 4
    $entry = Get-U32 $Bytes 8
    if ([uint64]$length + 12 -ne [uint64]$Bytes.Length) {
        Stop-WithError 'U2P payload length does not match the file length.'
    }
    if ($length -eq 0 -or $entry -lt $load -or [uint64]$entry -ge [uint64]$load + $length) {
        Stop-WithError 'U2P load/entry header is invalid.'
    }
}

function Test-Template([byte[]]$Bytes, [string]$ActualSha) {
    if ($ExpectedTemplateSha256 -notmatch '^[0-9a-f]{64}$') {
        Stop-WithError 'This injector was not finalized by the maintainer build.'
    }
    if ($ActualSha -ne $ExpectedTemplateSha256) {
        Stop-WithError 'Template SHA-256 does not match this injector. Keep the release files together.'
    }
    Test-OuterContainer $Bytes
    $manifest = Find-Manifest $Bytes
    $record = Get-PatchRecord $Bytes
    if ($record.Version -ne $PatchVersion -or $record.State -ne $PatchStateTemplate) {
        Stop-WithError 'Template patch record is not in the expected TEMPLATE state.'
    }
    if ($record.ApplLength -ne $manifest.PaddedLength -or
        (($record.ApplCrc -bxor $record.ApplCrcInv) -ne [uint32]::MaxValue)) {
        Stop-WithError 'Template APPL length/CRC record is invalid.'
    }
    if ($record.RomLength -ne $RomLength -or $record.RomCrc -ne $ZeroRomCrc32 -or
        (($record.RomCrc -bxor $record.RomCrcInv) -ne [uint32]::MaxValue)) {
        Stop-WithError 'Template ROM record is not the expected zero-filled slot.'
    }
    if ($manifest.RomCrc -ne $ZeroRomCrc32 -or
        -not (Test-ByteRange $Bytes $manifest.RomOffset $manifest.RomLength 0)) {
        Stop-WithError 'Template ROM payload is not completely zero-filled.'
    }
    if ((Get-Crc32 $Bytes $manifest.Offset $manifest.PaddedLength) -ne $record.ApplCrc) {
        Stop-WithError 'Template APPL CRC does not match its patch record.'
    }
    return [pscustomobject]@{ Manifest = $manifest; Record = $record }
}

function Test-Final([byte[]]$Bytes, [byte[]]$Rom, [int]$ManifestOffset, [int]$RecordOffset) {
    Test-OuterContainer $Bytes
    $manifest = Get-ManifestCandidate $Bytes $ManifestOffset
    if ($null -eq $manifest) { Stop-WithError 'Final APPL manifest validation failed.' }
    $record = Get-PatchRecord $Bytes
    if ($record.Offset -ne $RecordOffset -or $record.Version -ne $PatchVersion -or
        $record.State -ne $PatchStateReady) {
        Stop-WithError 'Final patch record validation failed.'
    }
    if ($record.ApplLength -ne $manifest.PaddedLength -or
        (($record.ApplCrc -bxor $record.ApplCrcInv) -ne [uint32]::MaxValue) -or
        (Get-Crc32 $Bytes $manifest.Offset $manifest.PaddedLength) -ne $record.ApplCrc) {
        Stop-WithError 'Final APPL length/CRC validation failed.'
    }
    if ($manifest.RomCrc -ne $ExpectedRomCrc32 -or $record.RomCrc -ne $ExpectedRomCrc32 -or
        (($record.RomCrc -bxor $record.RomCrcInv) -ne [uint32]::MaxValue)) {
        Stop-WithError 'Final ROM CRC validation failed.'
    }
    for ($i = 0; $i -lt $Rom.Length; $i++) {
        if ($Bytes[$manifest.RomOffset + $i] -ne $Rom[$i]) {
            Stop-WithError ("Final ROM byte mismatch at offset 0x{0:X}." -f $i)
        }
    }
    if ((Get-Sha256 $Bytes[$manifest.RomOffset..($manifest.RomOffset + $manifest.RomLength - 1)]) -ne $ExpectedRomSha256) {
        Stop-WithError 'Final embedded ROM SHA-256 validation failed.'
    }
    return [pscustomobject]@{ Manifest = $manifest; Record = $record }
}

$temporaryOutput = $null
$temporaryHash = $null
$outputHashPath = $null
try {
    $TemplatePath = [IO.Path]::GetFullPath($TemplatePath)
    $RomPath = [IO.Path]::GetFullPath($RomPath)
    $OutputPath = [IO.Path]::GetFullPath($OutputPath)

    if (-not [IO.File]::Exists($TemplatePath)) { Stop-WithError "Template not found: $TemplatePath" }
    if (-not [IO.File]::Exists($RomPath)) { Stop-WithError "ROM not found: $RomPath" }
    if (-not $OutputPath.EndsWith('.u2p', [StringComparison]::OrdinalIgnoreCase)) {
        Stop-WithError 'Output filename must end in .u2p.'
    }
    if ($OutputPath.Equals($TemplatePath, [StringComparison]::OrdinalIgnoreCase) -or
        $OutputPath.Equals($RomPath, [StringComparison]::OrdinalIgnoreCase)) {
        Stop-WithError 'Output path must differ from the template and ROM paths.'
    }

    # A failed regeneration must not leave an older personalized updater at the
    # requested output path where it could be mistaken for this run's result.
    $outputHashPath = $OutputPath + '.sha256'
    if ([IO.File]::Exists($OutputPath)) { [IO.File]::Delete($OutputPath) }
    if ([IO.File]::Exists($outputHashPath)) { [IO.File]::Delete($outputHashPath) }

    [byte[]]$template = [IO.File]::ReadAllBytes($TemplatePath)
    [byte[]]$rom = [IO.File]::ReadAllBytes($RomPath)
    $templateSha = Get-Sha256 $template
    if ($rom.Length -ne $RomLength) {
        Stop-WithError ("ROM must be exactly {0} bytes; found {1}." -f $RomLength, $rom.Length)
    }
    $romSha = Get-Sha256 $rom
    if ($romSha -ne $ExpectedRomSha256) {
        Stop-WithError "ROM SHA-256 is not the approved SuperCPU DOS 2.04 image.`nExpected: $ExpectedRomSha256`nActual:   $romSha"
    }
    if ((Get-Crc32 $rom 0 $rom.Length) -ne $ExpectedRomCrc32) {
        Stop-WithError 'ROM CRC32 failed despite matching SHA-256.'
    }

    $layout = Test-Template $template $templateSha
    $manifest = $layout.Manifest
    $record = $layout.Record

    [byte[]]$personalized = $template.Clone()
    [Array]::Copy($rom, 0, $personalized, $manifest.RomOffset, $rom.Length)
    Set-U32 $personalized ($manifest.Offset + 40) $ExpectedRomCrc32
    $headerCrc = Get-HeaderCrc $personalized $manifest.Offset 2
    Set-U32 $personalized ($manifest.Offset + 16) $headerCrc

    $applCrc = Get-Crc32 $personalized $manifest.Offset $manifest.PaddedLength
    Set-U32 $personalized ($record.Offset + 28) $applCrc
    Set-U32 $personalized ($record.Offset + 32) ([uint32]($applCrc -bxor [uint32]::MaxValue))
    Set-U32 $personalized ($record.Offset + 40) $ExpectedRomCrc32
    Set-U32 $personalized ($record.Offset + 44) ([uint32]($ExpectedRomCrc32 -bxor [uint32]::MaxValue))
    Set-U32 $personalized ($record.Offset + 20) $PatchStateReady

    $null = Test-Final $personalized $rom $manifest.Offset $record.Offset
    $outputSha = Get-Sha256 $personalized

    $outputDirectory = [IO.Path]::GetDirectoryName($OutputPath)
    if (-not [IO.Directory]::Exists($outputDirectory)) {
        [IO.Directory]::CreateDirectory($outputDirectory) | Out-Null
    }
    $temporaryOutput = $OutputPath + '.tmp.' + $PID
    $temporaryHash = $outputHashPath + '.tmp.' + $PID
    [IO.File]::WriteAllBytes($temporaryOutput, $personalized)
    [byte[]]$reopened = [IO.File]::ReadAllBytes($temporaryOutput)
    if ((Get-Sha256 $reopened) -ne $outputSha) {
        Stop-WithError 'Output reread verification failed.'
    }
    [IO.File]::WriteAllText($temporaryHash,
        ($outputSha + '  ' + [IO.Path]::GetFileName($OutputPath) + "`r`n"),
        (New-Object Text.UTF8Encoding($false)))
    Move-Item -LiteralPath $temporaryOutput -Destination $OutputPath -Force
    $temporaryOutput = $null
    Move-Item -LiteralPath $temporaryHash -Destination $outputHashPath -Force
    $temporaryHash = $null

    Write-Host 'Verified template SHA-256 :' $templateSha
    Write-Host 'Verified ROM SHA-256      :' $romSha
    Write-Host ('ROM slot                  : 0x{0:X}-0x{1:X}' -f $manifest.RomOffset, ($manifest.RomOffset + $manifest.RomLength - 1))
    Write-Host 'Final updater SHA-256     :' $outputSha
    Write-Host 'Created                    :' $OutputPath
    exit 0
} catch {
    if ($temporaryOutput -and [IO.File]::Exists($temporaryOutput)) {
        [IO.File]::Delete($temporaryOutput)
    }
    if ($temporaryHash -and [IO.File]::Exists($temporaryHash)) {
        [IO.File]::Delete($temporaryHash)
    }
    Write-Host ('ERROR: ' + $_.Exception.Message) -ForegroundColor Red
    exit 1
}
