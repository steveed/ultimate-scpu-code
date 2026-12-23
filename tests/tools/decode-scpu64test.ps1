param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string]$Path
)

$ErrorActionPreference = 'Stop'

$resolved = Resolve-Path -LiteralPath $Path
$bytes = [IO.File]::ReadAllBytes($resolved)
$signature = [Text.Encoding]::ASCII.GetBytes('S64FULL2')
$base = 0

# VICE's monitor SAVE command writes a two-byte load address. The diagnostic's
# SEQ writer emits the memory image directly.
if ($bytes.Length -ge 2 -and $bytes[0] -eq 0x00 -and $bytes[1] -eq 0x7A) {
    $base = 2
}

if ($bytes.Length -lt ($base + 0x400)) {
    throw "Result image is too short: $($bytes.Length) bytes"
}

for ($i = 0; $i -lt $signature.Length; $i++) {
    if ($bytes[$base + $i] -ne $signature[$i]) {
        throw "S64FULL2 signature not found at file offset $base"
    }
}

function HexByte([int]$Value) {
    return ('$' + $Value.ToString('X2'))
}

function ReadWord([int]$Offset) {
    return [int]$bytes[$base + $Offset] -bor `
        ([int]$bytes[$base + $Offset + 1] -shl 8)
}

function StatusName([int]$Value) {
    switch ($Value) {
        0x00 { return 'FAIL' }
        0x01 { return 'PASS' }
        0xFE { return 'NOT RUN' }
        0xFF { return 'SKIP' }
        default { return ('INVALID ' + (HexByte $Value)) }
    }
}

$tests = [ordered]@{
    0x10 = '65816 native-mode legacy'
    0x11 = '16-bit BCD ADC legacy'
    0x12 = '65816 widths/transfers/XBA'
    0x13 = 'direct-page relocation'
    0x14 = 'native stack/TCS/TSC/PEA'
    0x15 = 'JSL/RTL'
    0x16 = 'MVN'
    0x17 = 'MVP'
    0x18 = 'Mario-style RMW loop'
    0x19 = 'TSB/TRB/STZ'
    0x1A = 'native 16-bit BCD ADC/SBC'
    0x1B = 'long SuperRAM access'
    0x20 = 'legacy memory map'
    0x21 = 'RAM under BASIC ROM'
    0x22 = 'RAM under I/O'
    0x23 = 'RAM under KERNAL ROM'
    0x24 = 'all PLA combinations'
    0x25 = 'self-modifying/cache coherence'
    0x26 = 'hardware-register gate'
    0x27 = 'private SRAM aperture'
    0x28 = 'enhanced optimization selectors'
    0x29 = 'legacy optimization selectors'
    0x2A = '16-bit cross-page access'
    0x30 = 'legacy SuperRAM'
    0x31 = 'SuperRAM allocation sanity'
    0x32 = 'SuperRAM sparse all-page march'
    0x33 = 'SuperRAM walking data'
    0x34 = 'SuperRAM aliasing'
    0x35 = 'SuperRAM bank boundary'
    0x36 = 'SuperRAM MVN transfer'
    0x3F = 'destructive full SuperRAM march'
    0x40 = 'legacy Color RAM'
    0x41 = 'all Color RAM nibbles'
    0x42 = 'VIC raster counter/bit 8'
    0x43 = 'VIC mode registers'
    0x44 = 'sprite registers'
    0x45 = 'all sprite fetch/collision'
    0x46 = 'sprite fetch under I/O'
    0x47 = 'badline/border timing delta'
    0x48 = 'VIC optimization map'
    0x50 = 'legacy VIC IRQ'
    0x51 = 'legacy VIC banks'
    0x52 = 'standard text visual'
    0x53 = 'multicolor text visual'
    0x54 = 'extended-color text visual'
    0x55 = 'hires bitmap visual'
    0x56 = 'multicolor bitmap visual'
    0x57 = 'illegal VIC mode visual'
    0x58 = 'eight-sprite visual'
    0x59 = 'expanded/multicolor sprite visual'
    0x5A = 'sprite priority/collision visual'
    0x5B = 'raster multiplex visual'
    0x5C = 'guarded VSP visual'
    0x60 = 'legacy CIA ICR read-clear'
    0x61 = 'legacy CIA cascade'
    0x62 = 'CIA Timer A continuous'
    0x63 = 'CIA Timer A one-shot'
    0x64 = 'CIA ICR mask'
    0x65 = 'KERNAL IRQ vector'
    0x66 = 'KERNAL NMI vector'
    0x67 = 'CIA TOD BCD'
    0x68 = 'CIA2 port A/DDRA'
    0x69 = 'native 65816 IRQ'
    0x6A = 'WAI IRQ wake'
    0x6B = 'native 65816 NMI'
    0x6C = 'CIA serial/FLAG loopback'
}

$format = $bytes[$base + 0x08]
$done = $bytes[$base + 0x09]
Write-Output "S64FULL2 result: $resolved"
Write-Output ("Format {0}; DONE {1}" -f $format, (HexByte $done))
if ($format -ge 3) {
    $pages = $bytes[$base + 0x18]
    $storedChecksum = ReadWord 0x19
    $computedChecksum = 0
    for ($offset = 0; $offset -lt ($pages * 256); $offset++) {
        if ($offset -eq 0x19 -or $offset -eq 0x1A) {
            continue
        }
        $computedChecksum = ($computedChecksum + $bytes[$base + $offset]) -band 0xFFFF
    }
    $checksumStatus = if ($computedChecksum -eq $storedChecksum) { 'OK' } else { 'MISMATCH' }
    Write-Output ('Image: {0} pages; checksum ${1:X4} ({2})' -f `
        $pages, $storedChecksum, $checksumStatus)
}
Write-Output ("Turbo: pass {0}, fail {1}, skip {2}, first failure {3}" -f `
    $bytes[$base + 0x0C], $bytes[$base + 0x0D], $bytes[$base + 0x0E], `
    (HexByte $bytes[$base + 0x0A]))
Write-Output ("Normal: pass {0}, fail {1}, skip {2}, first failure {3}" -f `
    $bytes[$base + 0x0F], $bytes[$base + 0x10], $bytes[$base + 0x11], `
    (HexByte $bytes[$base + 0x0B]))

foreach ($mode in @(@('Turbo', 0x40), @('Normal', 0xC0))) {
    Write-Output ''
    Write-Output ($mode[0] + ' test status:')
    foreach ($entry in $tests.GetEnumerator()) {
        $code = [int]$entry.Key
        $status = $bytes[$base + [int]$mode[1] + $code]
        if ($format -ge 3 -and $status -eq 0xFE) {
            continue
        }
        Write-Output ('  {0}-{1:X2} {2,-7} {3}' -f $mode[0][0], $code, `
            (StatusName $status), $entry.Value)
    }
}

Write-Output ''
Write-Output 'Failure records:'
$failureCount = 0
for ($record = 0; $record -lt 16; $record++) {
    $offset = $base + 0x200 + ($record * 8)
    if ($bytes[$offset + 7] -ne 0xA5) {
        continue
    }
    $failureCount++
    $mode = if ($bytes[$offset] -eq 0) { 'T' } else { 'N' }
    $code = $bytes[$offset + 1]
    $address = [int]$bytes[$offset + 4] -bor `
        ([int]$bytes[$offset + 5] -shl 8) -bor `
        ([int]$bytes[$offset + 6] -shl 16)
    Write-Output ('  {0}-{1:X2}: expected ${2:X2}, actual ${3:X2}, address ${4:X6}' -f `
        $mode, $code, $bytes[$offset + 2], $bytes[$offset + 3], $address)
}
if ($failureCount -eq 0) {
    Write-Output '  none'
}

Write-Output ''
Write-Output 'Raw observation bytes ($7B40-$7BFF):'
for ($row = 0; $row -lt 0xC0; $row += 16) {
    $values = for ($column = 0; $column -lt 16; $column++) {
        $bytes[$base + 0x140 + $row + $column].ToString('X2')
    }
    Write-Output ('  ${0:X4}: {1}' -f (0x7B40 + $row), ($values -join ' '))
}

if ($bytes.Length -ge ($base + 0x500)) {
    $legacyBase = $base + 0x400
    $legacySignature = [Text.Encoding]::ASCII.GetString($bytes, $legacyBase, 8)
    Write-Output ''
    Write-Output ('Legacy page: signature {0}; format {1}; DONE {2}; failure bitmap ${3:X2}{4:X2}' -f `
        $legacySignature, $bytes[$legacyBase + 8], (HexByte $bytes[$legacyBase + 0x0C]), `
        $bytes[$legacyBase + 0x0D], $bytes[$legacyBase + 0x0E])
    Write-Output ('Legacy checksum: ${0:X2}{1:X2}' -f `
        $bytes[$legacyBase + 0xFF], $bytes[$legacyBase + 0xFE])
} else {
    Write-Output ''
    Write-Output 'Legacy page: not present (older 1024-byte export)'
}
