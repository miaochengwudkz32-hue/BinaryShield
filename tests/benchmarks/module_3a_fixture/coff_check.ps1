# COFF symbol table check for the Module 3A benchmark (B10) and its self-tests (G0.13, G0.14).
# Dot-sourced by test_module_3a.ps1. Read-only except New-InsertedBytes, which returns a new array.
# Rule (spec 5.2 step 11): if the input PointerToSymbolTable (P) is non-zero, the output pointer (P')
# must point to a symbol table and string table byte-identical to the input's, with the same
# NumberOfSymbols. If P is zero, the output pointer must be zero.

function Get-CoffHeader([byte[]]$Bytes) {
    if ($Bytes.Length -lt 0x100 -or $Bytes[0] -ne 0x4D -or $Bytes[1] -ne 0x5A) { throw 'not an MZ file' }
    $e = [BitConverter]::ToInt32($Bytes, 0x3C)
    if ($e -lt 0 -or ($e + 24) -gt $Bytes.Length) { throw 'bad e_lfanew' }
    if (-not ($Bytes[$e] -eq 0x50 -and $Bytes[$e + 1] -eq 0x45 -and $Bytes[$e + 2] -eq 0 -and $Bytes[$e + 3] -eq 0)) {
        throw 'no PE signature'
    }
    $fh = $e + 4
    return [pscustomobject]@{
        PointerToSymbolTable = [BitConverter]::ToUInt32($Bytes, $fh + 8)
        NumberOfSymbols      = [BitConverter]::ToUInt32($Bytes, $fh + 12)
    }
}

function New-InsertedBytes([byte[]]$Src, [int]$At, [byte[]]$Ins) {
    $dst = New-Object byte[] ($Src.Length + $Ins.Length)
    [Array]::Copy($Src, 0, $dst, 0, $At)
    [Array]::Copy($Ins, 0, $dst, $At, $Ins.Length)
    [Array]::Copy($Src, $At, $dst, $At + $Ins.Length, $Src.Length - $At)
    return ,$dst
}

function Test-CoffPointer([byte[]]$In, [byte[]]$Out) {
    $hi = Get-CoffHeader $In
    $ho = Get-CoffHeader $Out
    if ($hi.PointerToSymbolTable -eq 0) {
        if ($ho.PointerToSymbolTable -eq 0) { return (Ok 'no symbol table in input or output') }
        return (Bad 'input has no symbol table, but the output pointer is non-zero')
    }
    if ($ho.PointerToSymbolTable -eq 0) { return (Bad 'input has a symbol table, but the output pointer is zero') }
    if ($ho.NumberOfSymbols -ne $hi.NumberOfSymbols) {
        return (Bad ("NumberOfSymbols changed: {0} -> {1}" -f $hi.NumberOfSymbols, $ho.NumberOfSymbols))
    }
    $p = [long]$hi.PointerToSymbolTable
    $po = [long]$ho.PointerToSymbolTable
    $symLen = [long]$hi.NumberOfSymbols * 18
    if ($p + $symLen + 4 -gt $In.Length) { return (Bad 'input symbol table runs past the end of the file') }
    $strLen = [long][BitConverter]::ToUInt32($In, [int]($p + $symLen))
    if ($strLen -lt 4 -or $p + $symLen + $strLen -gt $In.Length) { return (Bad 'input string table is malformed') }
    if ($po + $symLen + $strLen -gt $Out.Length) { return (Bad ("output table at 0x{0:X} runs past the end of the file" -f $po)) }
    for ($i = 0; $i -lt $symLen + $strLen; $i++) {
        if ($In[$p + $i] -ne $Out[$po + $i]) {
            return (Bad ("symbol/string table byte differs at offset +0x{0:X} (input 0x{1:X}, output 0x{2:X})" -f $i, ($p + $i), ($po + $i)))
        }
    }
    return (Ok ("P=0x{0:X} -> P'=0x{1:X}; {2} symbols and {3}-byte string table identical" -f $p, $po, $hi.NumberOfSymbols, $strLen))
}
