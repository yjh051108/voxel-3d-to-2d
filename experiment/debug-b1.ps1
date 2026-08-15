# debug-b1.ps1 — 逐层检查 FF-B1 解析结果
$ErrorActionPreference = 'Stop'
function Get-NamedGrids([string]$content) {
  $grids = @{}
  $cur = $null
  foreach ($line in ($content -split "`r?`n")) {
    $lt = $line.Trim()
    if ($lt -match 'y\s*[:=：]?\s*(\d+)') { $cur = "y$([int]$Matches[1])"; if (-not $grids.ContainsKey($cur)) { $grids[$cur] = @() }; continue }
    if ($lt -match '^[.#S]+$' -and $null -ne $cur) {
      $row = $lt -replace 'S', '#' -replace ' ', ''
      if ($row.Length -gt 8) { $row = $row.Substring(0, 8) }
      if ($row.Length -lt 8) { $row = $row.PadRight(8, '.') }
      $grids[$cur] = @($grids[$cur]) + $row
      if ($grids[$cur].Count -gt 8) { $grids[$cur] = $grids[$cur][0..7] }
    }
  }
  return $grids
}
function Grids-ToBlocks($grids, [int]$flip) {
  $set = @{}
  foreach ($name in $grids.Keys) {
    if ($name -notmatch '^y(\d+)$') { continue }
    $rows = $grids[$name]; $y = [int]$Matches[1]
    if ($rows.Count -eq 0) { continue }
    for ($ri = 0; $ri -lt $rows.Count; $ri++) {
      $z = 7 - $ri; if ($flip -band 1) { $z = $ri }
      for ($ci = 0; $ci -lt 8; $ci++) {
        $x = $ci; if ($flip -band 2) { $x = 7 - $ci }
        if ($rows[$ri][$ci] -eq '#') { $set["$x,$y,$z"] = $true }
      }
    }
  }
  return $set
}
$c = Get-Content 'D:\dsh\我的世界增强模式\spatial-probe\run3\raw-FF-B1.json' -Raw | ConvertFrom-Json
$grids = Get-NamedGrids $c.choices[0].message.content
'--- 各层行数与内容 ---'
foreach ($y in 0..7) {
  $rows = $grids["y$y"]
  "$y : $($rows.Count) 行"
  $rows
}
$pred = Grids-ToBlocks $grids 0
$float = @()
foreach ($k in $pred.Keys) {
  $p = $k.Split(','); $x = [int]$p[0]; $yy = [int]$p[1]; $z = [int]$p[2]
  if ($yy -gt 0 -and -not $pred.ContainsKey("$x,$($yy - 1),$z")) { $float += $k }
}
"--- 悬空块 ($($float.Count)) ---"
$float
