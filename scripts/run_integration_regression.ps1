param(
    [string]$VivadoBin = '',
    [ValidateRange(1,5)][int]$K = 2,
    [string[]]$Cases = @('warmup','smoke','short_lt','short_eq','short_gt',
        'continuous','math_edges','bubbles','stall','stall_last','random','reset_pending','reset_valid'),
    [int[]]$Seeds = @(1,7,42),
    [switch]$Waves,
    [switch]$TraceSignals
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
if (!$VivadoBin) {
    $vivadoCommand = Get-Command vivado.bat -ErrorAction Stop
    $VivadoBin = Split-Path -Parent $vivadoCommand.Source
}
$compiler = Join-Path $VivadoBin 'xvlog.bat'
$elaborator = Join-Path $VivadoBin 'xelab.bat'
$simulator = Join-Path $VivadoBin 'xsim.bat'
foreach ($exe in @($compiler,$elaborator,$simulator)) {
    if (!(Test-Path -LiteralPath $exe)) { throw "Missing simulator executable: $exe" }
}
$rtl = @('rtl/datapath/prev_pluse_buffer.sv','rtl/datapath/complex_conj_mult.sv',
    'rtl/datapath/polarization_combine.sv','rtl/datapath/cordic_atan2_core.sv',
    'rtl/datapath/cordic_atan2_axis.sv','rtl/datapath/phase_unwrap_core.sv',
    'rtl/datapath/phase_unwrap_axis.sv','rtl/datapath/spatial_diff.sv',
    'rtl/top/axis_phase_datapath.sv')
$sourcePaths = @($rtl + 'tb/integration/tb_axis_phase_datapath_regression.sv' |
    ForEach-Object { (Join-Path $repo $_).Replace('\','/') })
$stamp = (Get-Date -Format 'yyyyMMdd_HHmmss') + '_' + [guid]::NewGuid().ToString('N').Substring(0,6)
$runDir = Join-Path $repo "bulid/regression/$stamp"
New-Item -ItemType Directory -Path $runDir -Force | Out-Null
$trackedPaths = $sourcePaths + $PSCommandPath + (Join-Path $PSScriptRoot 'regression_xsim.tcl')
$sourceHashes = @($trackedPaths | ForEach-Object {
    [pscustomobject]@{ Path=$_; SHA256=(Get-FileHash -LiteralPath $_ -Algorithm SHA256).Hash }
})
[ordered]@{ K=$K; Cases=$Cases; Seeds=$Seeds; VivadoBin=$VivadoBin;
    RealTop='axis_phase_datapath'; Sources=$sourceHashes } |
    ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $runDir 'manifest.json') -Encoding utf8
$results = @()
$oldWaveSetting = $env:AXIS_REGRESSION_WAVES
Push-Location $runDir
try {
    Write-Host "Regression artifacts: $runDir"
    $compileOutput = @(& $compiler -sv @sourcePaths 2>&1)
    $compileExit = $LASTEXITCODE
    $compileOutput | Out-File -LiteralPath 'compile-console.log' -Encoding utf8
    if ($compileExit -ne 0 -or ($compileOutput -match '^ERROR:')) {
        $compileOutput | Write-Host
        throw 'SystemVerilog compilation failed'
    }
    # Keep '=' quoted through Vivado's Windows .bat argument forwarding.
    $elabOutput = @(& $elaborator tb_axis_phase_datapath_regression -s regression_sim -timescale 1ns/1ps -debug all -generic_top ('"K={0}"' -f $K) 2>&1)
    $elabExit = $LASTEXITCODE
    $elabOutput | Out-File -LiteralPath 'elaborate-console.log' -Encoding utf8
    if ($elabExit -ne 0 -or ($elabOutput -match '^ERROR:')) {
        $elabOutput | Write-Host
        throw 'Elaboration failed'
    }
    $env:AXIS_REGRESSION_WAVES = $(if($Waves) {'1'} else {'0'})
    $tcl = (Join-Path $PSScriptRoot 'regression_xsim.tcl').Replace('\','/')
    foreach ($case in $Cases) {
        if ($case -notmatch '^[a-z_]+$') { throw "Invalid case name: $case" }
        $caseSeeds = @(1)
        if($case -eq 'random' -or $case -eq 'bubbles') { $caseSeeds = $Seeds }
        foreach ($seedValue in $caseSeeds) {
            $name = "${case}_seed${seedValue}"
            $simArgs = @('regression_sim','-tclbatch',$tcl,'-log',"$name.log",
                '-wdb',"$name.wdb",'-testplusarg',('"CASE={0}"' -f $case),'-testplusarg',('"SEED={0}"' -f $seedValue))
            if($TraceSignals) { $simArgs += @('-testplusarg','TRACE') }
            $simOutput = @(& $simulator @simArgs 2>&1)
            $simExit = $LASTEXITCODE
            $simOutput | Out-File -LiteralPath "$name.console.log" -Encoding utf8
            # XSim may return zero even for $fatal: require an explicit PASS.
            $passed = $simExit -eq 0 -and
                ($simOutput -match "^REGRESSION_RESULT case=$case seed=$seedValue PASS errors=0$").Count -eq 1 -and
                ($simOutput -match '^(FAIL |Fatal:|ERROR:)').Count -eq 0
            $status = if($passed) {'PASS'} else {'FAIL'}
            Write-Host "$status $case seed=$seedValue"
            $simOutput | Where-Object { $_ -match '^(COUNTS|COVER|REGRESSION_RESULT|DIAG)' } | Write-Host
            $results += [pscustomobject]@{Case=$case; Seed=$seedValue; Status=$status; ExitCode=$simExit; Log="$name.log"}
        }
    }
    foreach($entry in $sourceHashes) {
        if((Get-FileHash -LiteralPath $entry.Path -Algorithm SHA256).Hash -ne $entry.SHA256) {
            throw "Source changed during regression: $($entry.Path)"
        }
    }
    $results | Export-Csv -LiteralPath 'results.csv' -NoTypeInformation -Encoding utf8
    ConvertTo-Json -InputObject @($results) -Depth 4 | Set-Content -LiteralPath 'results.json' -Encoding utf8
} finally {
    $env:AXIS_REGRESSION_WAVES = $oldWaveSetting
    Pop-Location
}
$failed = @($results | Where-Object Status -eq 'FAIL').Count
Write-Host "Finished: $($results.Count - $failed) PASS, $failed FAIL. $runDir"
if($failed) { exit 1 }
exit 0
