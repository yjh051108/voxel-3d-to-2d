# rescore-c.ps1 — 用正确的 L 墙真值重算第一阶段 C1/C2
$ErrorActionPreference = 'Stop'

function New-GTLwall {
  $gt = @{}
  # 南墙 z=1, x=1..5, y=0..2, 门洞 (3,1) y=0..1 空
  foreach ($x in 1..5) { foreach ($y in 0..2) { if (-not ($x -eq 3 -and $y -le 1)) { $gt["$x,$y,1"] = $true } } }
  # 西墙 x=1, z=2..5, y=0..2
  foreach ($z in 2..5) { foreach ($y in 0..2) { $gt["1,$y,$z"] = $true } }
  return $gt
}
$GT = New-GTLwall

function New-GTViews($gt) {
  $views = @{}
  $rows = @()
  foreach ($z in 7..0) {
    $row = ''
    foreach ($x in 0..7) {
      $f = $false; foreach ($y in 0..7) { if ($gt.ContainsKey("$x,$y,$z")) { $f = $true; break } }
      $row += if ($f) { '#' } else { '.' }
    }
    $rows += $row
  }
  $views['TOP'] = $rows
  $rows = @()
  foreach ($y in 7..0) {
    $row = ''
    foreach ($x in 0..7) {
      $f = $false; foreach ($z in 0..7) { if ($gt.ContainsKey("$x,$y,$z")) { $f = $true; break } }
      $row += if ($f) { '#' } else { '.' }
    }
    $rows += $row
  }
  $views['FRONT'] = $rows
  $rows = @()
  foreach ($y in 7..0) {
    $row = ''
    foreach ($z in 0..7) {
      $f = $false; foreach ($x in 0..7) { if ($gt.ContainsKey("$x,$y,$z")) { $f = $true; break } }
      $row += if ($f) { '#' } else { '.' }
    }
    $rows += $row
  }
  $views['SIDE'] = $rows
  return $views
}
$GTViews = New-GTViews $GT
'--- 正确 GT 三视图（L 墙） ---'
foreach ($n in @('TOP','FRONT','SIDE')) { "${n}:"; $GTViews[$n] }

function Get-NamedGrids([string]$content) {
  $grids = @{}
  $cur = $null
  foreach ($line in ($content -split "`r?`n")) {
    $lt = $line.Trim()
    if ($lt -match '^y\s*[:=：]?\s*(\d+)') { $cur = "y$([int]$Matches[1])"; if (-not $grids.ContainsKey($cur)) { $grids[$cur] = @() }; continue }
    if ($lt -match '^\s*(TOP|FRONT|SIDE)\s*[:：]?\b') { $cur = $Matches[1].ToUpper(); if (-not $grids.ContainsKey($cur)) { $grids[$cur] = @() }; continue }
    if ($lt -match '^[.#]+$' -and $null -ne $cur) {
      $row = $lt -replace ' ', ''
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
    $rows = $grids[$name]
    if ($rows.Count -eq 0) { continue }
    $vn = $null
    if ($name -eq 'TOP') { $vn = 'TOP' } elseif ($name -eq 'FRONT') { $vn = 'FRONT' } elseif ($name -eq 'SIDE') { $vn = 'SIDE' } else { continue }
    for ($ri = 0; $ri -lt $rows.Count; $ri++) {
      $a = 7 - $ri; if ($flip -band 1) { $a = $ri }
      for ($ci = 0; $ci -lt 8; $ci++) {
        $b = $ci; if ($flip -band 2) { $b = 7 - $ci }
        if ($rows[$ri][$ci] -eq '#') { $set["$vn,$b,$a"] = $true }
      }
    }
  }
  return $set
}

foreach ($tag in @('C1', 'C2')) {
  $c = Get-Content "D:\dsh\我的世界增强模式\spatial-probe\run\raw-$tag.json" -Raw | ConvertFrom-Json
  $views = Get-NamedGrids $c.choices[0].message.content
  $best = $null
  foreach ($flip in 0..3) {
    $set = Grids-ToBlocks $views $flip
    $acc = @{}; $tot = 0
    foreach ($n in @('TOP','FRONT','SIDE')) {
      $gset = @{}
      $r = $GTViews[$n]
      for ($ri = 0; $ri -lt 8; $ri++) { for ($ci = 0; $ci -lt 8; $ci++) {
        if ($r[$ri][$ci] -eq '#') { $gset["$ci,$(7-$ri)"] = $true }
      } }
      $pset = @{}
      foreach ($k in $set.Keys) {
        if (-not $k.StartsWith("$n,")) { continue }
        $parts = $k.Split(','); $pset["$($parts[1]),$($parts[2])"] = $true
      }
      $inter = 0; foreach ($k in $pset.Keys) { if ($gset.ContainsKey($k)) { $inter++ } }
      $union = $gset.Count + $pset.Count - $inter
      $acc[$n] = if ($union -gt 0) { [math]::Round($inter / $union, 4) } else { 0 }
      $tot += $acc[$n]
    }
    $avg = [math]::Round($tot / 3, 4)
    if ($null -eq $best -or $avg -gt $best.avg) { $best = @{ avg = $avg; flip = $flip; acc = $acc } }
  }
  "$tag : 修正后 avg=$($best.avg) flip=$($best.flip) TOP=$($best.acc['TOP']) FRONT=$($best.acc['FRONT']) SIDE=$($best.acc['SIDE'])"
}
