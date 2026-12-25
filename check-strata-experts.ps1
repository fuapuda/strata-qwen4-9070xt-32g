# Strata expert-tier quick check: run after loading the model.
# PASS = all experts in VRAM/page-locked RAM (decode never reads SSD).
# Usage: powershell -ExecutionPolicy Bypass -File check-strata-experts.ps1 -LogPath "<LOG_PATH from strata-<model>.json>"
param(
  [string]$LogPath = "$env:LOCALAPPDATA\Strata\install\strata-qwen4-35b-a3b-ud-iq4_xs.log"
)
$log = Get-Content $LogPath
$idx = ($log | Select-String "engine started" | Select-Object -Last 1).LineNumber
$run = $log[($idx-1)..($log.Count-1)]

$copy = ($run | Select-String "pinned cache complement ready: resident ([\d.]+) GiB" | Select-Object -Last 1)
$tier = ($run | Select-String "file tier ([\d.]+) GiB" | Select-Object -Last 1)
$mode = ($run | Select-String "resident RAM mode: .*" | Select-Object -Last 1)

if (-not $copy) { "Engine not fully loaded yet (no complement line in this run)."; exit }

"pinned RAM copy : $($copy.Matches[0].Groups[1].Value) GiB"
"SSD file tier   : $($tier.Matches[0].Groups[1].Value) GiB"
$mode.Line
if ([double]$tier.Matches[0].Groups[1].Value -eq 0) {
    "==> PASS: no experts on SSD, decode path is file-read-free"
} else {
    "==> WARN: $($tier.Matches[0].Groups[1].Value) GiB of coldest experts fell to SSD."
    "    Impact: brief slowdown on topic switches / long chats; hot path still in RAM."
    "    Fix: close big RAM apps and reload, or check STRATA_RESIDENT_HEADROOM_GIB (must be set, see README)."
}
