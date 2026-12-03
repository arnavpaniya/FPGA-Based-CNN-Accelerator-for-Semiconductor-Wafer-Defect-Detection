# Runs all Member 3 testbenches (10 unit + 1 integration) in Icarus Verilog & Vivado XSim.
$ErrorActionPreference = 'Continue'
$m3 = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $m3

New-Item -ItemType Directory -Force -Path simulation\logs, simulation\waveforms, simulation\test_results | Out-Null

python python_reference\generate_test_vectors.py
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$vivadoBin = "C:\Xilinx\2025.1\Vivado\bin"
$hasXsim = Test-Path "$vivadoBin\xsim.bat"
$fail = 0
$allRtl = Get-ChildItem rtl\*.sv | Sort-Object Name | ForEach-Object { "rtl\$($_.Name)" }

foreach ($tb in Get-ChildItem testbench\tb_*.sv | Sort-Object Name) {
    $name = $tb.BaseName
    switch ($name) {
        "tb_activation_unit"         { $srcs = @("rtl\relu_unit.sv", "rtl\activation_unit.sv") }
        "tb_fc_controller"           { $srcs = @("rtl\fc_mac.sv", "rtl\fc_controller.sv") }
        "tb_member3_postprocess_top" { $srcs = $allRtl }
        default                      { $srcs = @("rtl\$($name.Substring(3)).sv") }
    }

    $ivLog = "simulation\logs\${name}_iverilog.log"
    $ivArgs = @("-g2012", "-Wall", "-o", "simulation\$name.vvp") + $srcs + @("testbench\$name.sv")
    & iverilog @ivArgs > $ivLog 2>&1
    if ($LASTEXITCODE -eq 0) {
        & vvp -n "simulation\$name.vvp" >> $ivLog 2>&1
    }
    $ivRes = (Select-String -Path $ivLog -Pattern '^(PASS|FAIL):' | Select-Object -Last 1).Line
    if (-not $ivRes -or -not $ivRes.StartsWith("PASS:")) { $fail = 1 }
    Write-Output "[iverilog] $ivRes"

    if ($hasXsim) {
        $xsLog = "simulation\logs\${name}_xsim.log"
        $srcLine = ($srcs -join " ") + " testbench\$name.sv"
        $snap = "sim_$($name.Substring(3))"
        cmd /c "$vivadoBin\xvlog.bat -sv $srcLine > $xsLog 2>&1 && $vivadoBin\xelab.bat $name -s $snap >> $xsLog 2>&1 && $vivadoBin\xsim.bat $snap -runall >> $xsLog 2>&1"
        $xsRes = (Select-String -Path $xsLog -Pattern '^(PASS|FAIL):' | Select-Object -Last 1).Line
        if (-not $xsRes -or -not $xsRes.StartsWith("PASS:")) { $fail = 1 }
        Write-Output "[xsim]     $xsRes"
    }
}

Remove-Item -Recurse -Force -ErrorAction SilentlyContinue xsim.dir, xvlog.log, xvlog.pb, xelab.log, xelab.pb, xsim.log, xsim.jou, xsim*.backup.log, webtalk*.jou, webtalk*.log, dfx_runtime.txt, *.wdb, simulation\*.vvp
exit $fail
